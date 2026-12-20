part of 'contest_state_change_handler.dart';

/// Commits signed-off QSOs and rolls the run into its next question.
mixin _RoundRunner on ContestHandlerBase {
  /// Writes the QSO to the database and updates the score.
  ///
  /// This never waits for audio and is never cancelled by Esc or a newer
  /// transmission, so a signed-off QSO is on screen and in the log immediately.
  /// A failed insert or scoring error is logged and swallowed; it is never
  /// allowed to block [AdvanceAfterSignOff].
  @override
  Future<void> _commitQso(CommitQso effect) async {
    if (effect.submitCall.isEmpty || effect.submitExchange.isEmpty) {
      log.warn(
        'QSO skipped: his call or exchange is empty',
        tag: 'contest.state',
        fields: <String, Object?>{
          'call': effect.submitCall,
          'exchange': effect.submitExchange,
        },
      );
      return;
    }
    try {
      final qso = await _insertQso(effect);
      await _recordQso(effect, qso);
    } on Object catch (error, stackTrace) {
      log.error(
        'failed to log the QSO',
        tag: 'contest.state',
        fields: <String, Object?>{'call': effect.submitCall},
        error: CaughtError(error, stackTrace),
      );
    }
  }

  /// Inserts the row, locking the phonic directories that were actually heard.
  ///
  /// The table has no unique constraint, so the insert always produces a row.
  Future<QsoTableData> _insertQso(CommitQso effect) async {
    final accentDir =
        effect.accentDir ?? _accentResolver.resolveIncoming(effect.correctCall);
    final phonicType = _contestDataManager.appSettings.phonicType;
    final callPhonicDirs = _audioLoader.resolvePhonicDirs(
      accentDir,
      effect.correctCall,
      phonicType,
    );
    final spokenExchange = _contestType.formatExchangeForAudio(
      effect.correctExchange,
    );
    final exchangePhonicDirs = _audioLoader.resolvePhonicDirs(
      accentDir,
      spokenExchange,
      phonicType,
    );

    return await _appDatabase.qsoTable.insertReturning(
      QsoTableCompanion.insert(
        utcInSeconds: _contestTimer.elapseTime.inSeconds,
        runId: _contestRunId,
        stationCallsign: _stationCallsign,
        callsign: effect.submitCall,
        callsignCorrect: effect.correctCall,
        exchange: _contestType.exchangeManager.processExchange(
          effect.submitExchange,
        ),
        exchangeCorrect: effect.correctExchange,
        accentDir: Value(accentDir),
        phonicType: Value(phonicType.name),
        callPhonicDirs: Value(callPhonicDirs.join(',')),
        exchangePhonicDirs: Value(exchangePhonicDirs.join(',')),
        isMarked: Value(effect.marked),
        exchangeReadText: Value(spokenExchange),
      ),
    );
  }

  /// Scores the fresh row against every QSO of the run and logs it.
  Future<void> _recordQso(CommitQso effect, QsoTableData qso) async {
    final latestQsos =
        await (_appDatabase.qsoTable.select()
              ..where((row) => row.runId.equals(_contestRunId)))
            .get();

    log.info(
      'QSO logged',
      tag: 'contest.qso',
      fields: {
        'runId': _contestRunId,
        'qsoId': qso.id,
        'elapsedSeconds': qso.utcInSeconds,
        'call': effect.submitCall,
        'exchange': qso.exchange,
        'correctCall': effect.correctCall,
        'correctExchange': effect.correctExchange,
        'duplicate': isDuplicateQso(latestQsos, qso),
      },
    );
    _scoreManager.addQso(latestQsos, qso);
  }

  /// Rolls into the next question once the signed-off QSO left the machine.
  ///
  /// The next question is drawn immediately so its clips are pre-synthesised
  /// while the sign-off is still audible; only the transition waits for that
  /// audio to finish (or for Esc to stop it). Never cancelled, so Esc during the
  /// sign-off still leaves the state machine and cannot freeze the run.
  @override
  Future<void> _advanceAfterSignOff(AdvanceAfterSignOff effect) async {
    if (_disposed) {
      return;
    }
    final contestAnswer = await _generateNextAnswer(
      workedCallsign: effect.workedCallsign,
    );
    if (contestAnswer == null || _disposed) {
      return;
    }

    final nextPileupAccents = _accentResolver.resolveAll(
      contestAnswer.pileupCallsigns,
    );
    // Use the sign-off window to fetch and decode the next question's clips, so
    // the transition starts from the shared cache instead of the network.
    unawaited(
      _prefetchAnswerAudio(contestAnswer, pileupAccents: nextPileupAccents),
    );

    await _waitAudioNotPlaying();
    if (_disposed) {
      return;
    }
    await _dispatch(
      EvtRoundReplaced(
        nextAnswer: contestAnswer,
        pileupAccents: nextPileupAccents,
        reason: RoundReplaceReason.nextCall,
      ),
    );
  }

  /// F1 (`cq`) / F8 (`noCopy`) in a live round: drop the round without logging
  /// it, then start a fresh question. The abandoned station goes back into the
  /// pool and, in pile-up mode, stays audible as an interferer — except in
  /// `WaitingCallCopy`, where the whole batch is replaced.
  @override
  Future<void> _abandonAndFetchNext(
    AbandonAndFetchNext effect, {
    int? batchGen,
  }) async {
    // The CQ / NO COPY clip started in the same effect list already bumped the
    // generation and became this batch's token. Any newer key that stops the
    // audio invalidates the skip, so Esc can never pull in the next question.
    final generation = batchGen ?? _txGeneration;
    _cancelPreparedAudio();
    _retryTimer?.cancel();
    _retryTimer = null;

    await _waitAudioNotPlaying();
    if (_disposed || generation != _txGeneration) {
      return;
    }

    final abandonedState = effect.abandonedState;
    final requeuedCallsign = _abandonedCallsign(abandonedState);
    final replacePileup = abandonedState is WaitingCallCopy;
    log.info(
      'round abandoned',
      tag: 'contest.state',
      fields: <String, Object?>{
        'runId': _contestRunId,
        'reason': effect.reason.name,
        'from': '${abandonedState.runtimeType}',
        'requeuedCallsign': requeuedCallsign,
        'replacePileup': replacePileup,
      },
    );

    final contestAnswer = await _generateNextAnswer(
      requeueCallsign: requeuedCallsign,
      replacePileup: replacePileup,
    );
    if (contestAnswer == null || _disposed || generation != _txGeneration) {
      return;
    }

    final pileupAccents = _accentResolver.resolveAll(
      contestAnswer.pileupCallsigns,
    );
    await _dispatch(
      EvtRoundReplaced(
        nextAnswer: contestAnswer,
        pileupAccents: pileupAccents,
        reason: effect.reason == AbandonReason.cq
            ? RoundReplaceReason.abandonCq
            : RoundReplaceReason.noCopy,
      ),
    );
  }

  /// The station currently being worked or heard, or null outside a question.
  String? _abandonedCallsign(SingleCallRunState state) => switch (state) {
    WaitingCallCopy s => s.currentCallAnswer,
    HeRepeatingCall s => s.currentCallAnswer,
    HeAskingMyExchange s => s.currentCallAnswer,
    WaitingHisExchange s => s.currentCallAnswer,
    SendingMyReport s => s.currentCallAnswer,
    SpListeningCq s => s.currentCallAnswer,
    SpWaitingHisExchange s => s.currentCallAnswer,
    _ => null,
  };

  /// Produces the next question, or `null` once the answer sequence is
  /// exhausted (in which case the run is finished and the review is shown).
  /// [requeueCallsign] is passed only from the abandon path; [workedCallsign]
  /// is passed after completing a QSO so pile-up mode consumes the worked
  /// caller and retains unworked callers for the next round.
  Future<ContestAnswer?> _generateNextAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) async {
    try {
      // A new question gets a fresh phonic-lock round and a fresh accent memo;
      // the prefetch below resolves and locks its callers while the previous
      // sign-off finishes.
      _roundGeneration++;
      _audioLoader.beginRound();
      _accentResolver.beginRound();
      return _answerGenerator.generateAnswer(
        requeueCallsign: requeueCallsign,
        workedCallsign: workedCallsign,
        replacePileup: replacePileup,
      );
    } on AnswerSourceExhausted catch (end) {
      // Finish the final sign-off before stopping audio and saving the review.
      await _waitAudioNotPlaying();
      if (_disposed) {
        return null;
      }
      log.info(
        'Answer sequence completed',
        tag: 'contest',
        fields: {'runId': _contestRunId, 'reason': end.reason},
      );
      _onAnswersExhausted?.call(end.reason);
      return null;
    }
  }
}
