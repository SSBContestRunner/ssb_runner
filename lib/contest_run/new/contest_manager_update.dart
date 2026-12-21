part of 'contest_manager.dart';

extension ContestManagerLifecycle on ContestManager {
  /// Enters the 3-2-1 window. Audio and the clock stay frozen until
  /// [completeResume] runs, so the countdown never counts as practice time.
  void _setSessionPhase(ContestSessionPhase phase, {String reason = ''}) {
    if (_sessionPhase == phase) {
      return;
    }
    final previous = _sessionPhase;
    _sessionPhase = phase;
    log.info(
      'session phase',
      tag: 'contest',
      fields: {
        'from': previous.name,
        'to': phase.name,
        if (reason.isNotEmpty) 'reason': reason,
      },
    );
    _sessionPhaseStreamController.sink.add(phase);
  }

  void _recordAnswer(ContestAnswer answer) {
    log.info(
      'Answer served',
      tag: 'contest.answer',
      fields: {
        'runId': _activeRun?.runId,
        'questionIndex': _eventLog.length + 1,
        'answerSource': _answerSourceName,
        'elapsedMs': contestTimer.elapseTime.inMilliseconds,
        'call': answer.callSign,
        'exchange': answer.exchange,
        'pileupCallsigns': answer.pileupCallsigns,
        if (answer.pileupExchanges.length > 1)
          'pileupExchanges': answer.pileupExchanges,
      },
    );
    _eventLog.add(
      TrainingRunEvent(
        elapsedMs: contestTimer.elapseTime.inMilliseconds,
        type: 'answer',
        answer: TrainingRecordedAnswer(
          callsign: answer.callSign,
          exchange: answer.exchange,
          pileupCallsigns: answer.pileupCallsigns,
          pileupExchanges: answer.pileupExchanges,
        ),
        modeId: answer.mode.id,
      ),
    );
  }

  /// Start hooks: the starter published the run it froze.
  void _adoptRun(
    TrainingRunMetadata run,
    ContestType type, {
    required bool isReplay,
  }) {
    _questionMarks.reset();
    _activeRun = run;
    _activeContestType = type;
    _answerSourceName = isReplay ? 'recorded-replay' : 'live';
  }

  /// Start hooks: the running manager exists, so the run may be announced.
  void _bindRun(String runId, ContestRunningManager manager) {
    _contestTypeStreamController.sink.add(manager.deps.contestType);
    // Emit the run id only once the new running manager is in place: listeners
    // (score area, QSO list) immediately bind to `contestRunningManager`, so an
    // early emit would bind them to the previous run.
    contestRunningManager = manager;
    _contestRunIdStreamController.sink.add(runId);
    _currentContestRunId = runId;
    _isContestRunning = true;
    _isContestRunningStreamController.sink.add(true);
    _setSessionPhase(ContestSessionPhase.running);
  }

  /// Start hooks: the run-start header row is in the log.
  void _onHeaderPersisted(String runId, int elapsedMs) {
    if (_activeRun?.runId == runId) {
      _audioPlayer.recordDbHeaderMs(elapsedMs);
    }
    log.info(
      'run-start header persisted',
      tag: 'audio.latency',
      fields: <String, Object?>{'runId': runId, 'dbHeaderMs': elapsedMs},
    );
  }

  void _logStopped(TrainingRunMetadata? run, String reason) {
    log.info(
      'Training stopped',
      tag: 'contest',
      fields: {
        'runId': run?.runId,
        'elapsedMs': contestTimer.elapseTime.inMilliseconds,
        'answerCount': _eventLog.length,
        'reason': reason,
      },
    );
  }

  void _leaveRunningState(ContestRunningManager? runningManager) {
    _isContestRunning = false;
    _isContestRunningStreamController.sink.add(false);
    _setSessionPhase(ContestSessionPhase.settling);
    contestTimer.stop();
    runningManager?.stop();
    _questionMarks.reset();
    audioLoader.cancelWarmUp();
    _audioPlayer
      ..setTrainingProfile(null)
      ..stopPlay();
    // Prepare the next run's floor while the app sits on standby.
    prepareNoiseBedForNextRun(
      settings: appSettings,
      isAudioActive: _audioPlayer.isPlaying,
    );
  }

  void _startSettlement(
    TrainingRunMetadata run,
    ContestType contestType,
    String reason,
    ({
      List<TrainingRunEvent> events,
      DateTime endedAt,
      ContestRunningManager? runningManager,
    })
    settlement,
  ) {
    // Snapshot and clear now, then persist before announcing the review: the
    // review stream is what callers and tests treat as "run fully saved".
    _eventLog.clear();
    final pending = _completeRun(run, contestType, reason, settlement);
    _pendingCompletion = pending;
    unawaited(
      pending.whenComplete(_finishSettlement).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        log.error(
          'settlement failed unexpectedly',
          tag: 'contest',
          error: CaughtError(error, stackTrace),
        );
        _notifySettlementFailure('$error');
        return false;
      }),
    );
  }

  void _finishSettlement() {
    _pendingCompletion = null;
    if (_sessionPhase == ContestSessionPhase.settling) {
      _setSessionPhase(ContestSessionPhase.idle);
    }
  }

  void _notifySettlementFailure(String reason) {
    if (_settlementFailureController.isClosed) return;
    _settlementFailureController.add(reason);
  }

  Future<bool> _completeRun(
    TrainingRunMetadata run,
    ContestType contestType,
    String endReason,
    ({
      List<TrainingRunEvent> events,
      DateTime endedAt,
      ContestRunningManager? runningManager,
    })
    settlement,
  ) async {
    try {
      // Wait only for accepted QSO writes and mark writes, never for the TU
      // clip or the next-question prefetch.
      await settlement.runningManager?.flushPersistence();
      await PracticeRunMarkStore.waitForPendingWrites();
      final eventsSaved = await _records.persistEvents(
        run.runId,
        settlement.events,
      );
      final reviewSaved = await _reviews.finish(
        run,
        contestType,
        endReason,
        endedAt: settlement.endedAt,
      );
      if (!eventsSaved || !reviewSaved) {
        log.error(
          'run settlement could not be fully saved',
          tag: 'contest',
          fields: {
            'runId': run.runId,
            'eventsSaved': eventsSaved,
            'reviewSaved': reviewSaved,
          },
        );
        _notifySettlementFailure(
          'eventsSaved=$eventsSaved reviewSaved=$reviewSaved',
        );
        return false;
      }
      return true;
    } on Object catch (error, stackTrace) {
      log.error(
        'run settlement failed',
        tag: 'contest',
        fields: {'runId': run.runId},
        error: CaughtError(error, stackTrace),
      );
      _notifySettlementFailure('$error');
      return false;
    }
  }
}
