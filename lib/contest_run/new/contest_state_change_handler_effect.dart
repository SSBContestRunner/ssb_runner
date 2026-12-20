part of 'contest_state_change_handler.dart';

/// Executes the declarative effect list of one transition.
mixin _EffectRunner on ContestHandlerBase {
  /// Executes every effect of one transition, in order.
  ///
  /// Invocations are not chained: a stop or a new transmission must be able to
  /// interrupt an effect list that is waiting for audio, which the transaction
  /// generation (the "batch token") makes safe. Effects are split in two:
  ///
  /// * **cancellable** effects (audio, focus, timers, round skipping) are
  ///   skipped once an `Esc` or a newer transmission bumped [_txGeneration], so
  ///   a stopped clip can never trigger the wrong follow-up;
  /// * **mandatory** effects ([CommitQso], [ClearInput], [AdvanceAfterSignOff],
  ///   [StopAudio]) always run, so a signed-off QSO is never lost and the
  ///   machine never parks in the sign-off state.
  Future<void> runEffects(List<QsoEffect> effects) async {
    if (_prepareUnmatchedReplay(effects)) {
      return;
    }
    final commitGuard = _startCommitGuard(effects);
    try {
      await _applyEffects(effects);
    } finally {
      _finishCommitGuard(commitGuard);
    }
  }

  Completer<void>? _startCommitGuard(List<QsoEffect> effects) {
    if (!effects.any((effect) => effect is CommitQso)) return null;
    final guard = Completer<void>();
    final future = guard.future;
    _pendingWrites.add(future);
    unawaited(future.whenComplete(() => _pendingWrites.remove(future)));
    return guard;
  }

  void _finishCommitGuard(Completer<void>? guard) {
    if (guard != null && !guard.isCompleted) {
      guard.complete();
    }
  }

  Future<void> _applyEffects(List<QsoEffect> effects) async {
    int? batchGen;
    for (final effect in effects) {
      // Disposed runs still execute mandatory effects (the sign-off commit)
      // and skip everything that only mattered to the dead presentation.
      if (_disposed && !_isMandatoryEffect(effect)) {
        continue;
      }
      if (_supersededBatch(effect, batchGen)) {
        continue;
      }
      // Our own transmission defines the batch token for the rest of the
      // list, so it is applied here instead of inside [_runEffect].
      batchGen = effect is PlayMyAudio
          ? await _playMyAudio(effect)
          : await _runEffect(effect, batchGen: batchGen);
    }
  }

  bool _prepareUnmatchedReplay(List<QsoEffect> effects) {
    // The unmatched Enter readback is its own single-effect batch. Compare its
    // value key with the active request before touching any timer, so a repeat
    // of the same draft coalesces instead of cancelling and restarting itself.
    if (effects.length == 1 && effects.single is SendUnmatchedCallThenReplay) {
      _acceptUnmatchedCallThenReplay(
        effects.single as SendUnmatchedCallThenReplay,
      );
      return true;
    }
    // Any other new transition invalidates a pending no-match replay unless it
    // is the transition that schedules one. Relying on the generation alone
    // would miss consecutive submissions that never transmitted our audio.
    if (!effects.any((effect) => effect is DelayedRemoteAudio)) {
      final hadUnmatched = _cancelDelayedReplay();
      // A new batch owns the listening timeout again. If the readback had
      // suspended it, restore it unless a pause/dispose or a later
      // UpdateRetryTimer in this same batch supersedes the decision.
      if (hadUnmatched && _retryArmed && !_isPaused && !_disposed) {
        _armRetryTimer();
      }
    }
    return false;
  }

  /// Whether a disposed run must stop before [effect] instead of skipping it.
  bool _endsRun(QsoEffect effect) => _disposed && !_isMandatoryEffect(effect);

  /// Whether [effect] belongs to a transmission that has already been stopped.
  bool _supersededBatch(QsoEffect effect, int? batchGen) =>
      !_isMandatoryEffect(effect) &&
      batchGen != null &&
      batchGen != _txGeneration;

  /// Whether [effect] must run even after Esc, a new transmission or dispose.
  bool _isMandatoryEffect(QsoEffect effect) =>
      effect is CommitQso ||
      effect is ClearInput ||
      effect is AdvanceAfterSignOff ||
      effect is StopAudio;

  /// Runs one effect and returns the batch token the list keeps using.
  Future<int?> _runEffect(QsoEffect effect, {int? batchGen}) async {
    await _waitUntilResumed();
    if (_endsRun(effect)) {
      return batchGen;
    }
    final pending =
        _playbackEffect(effect, batchGen: batchGen) ??
        _stateEffect(effect, batchGen: batchGen);
    if (pending != null) {
      await pending;
    }
    return batchGen;
  }

  /// The effects that touch audio, timers or the no-match replay.
  Future<void>? _playbackEffect(QsoEffect effect, {int? batchGen}) =>
      switch (effect) {
        PlayRemoteAudio() => _playRemoteAudio(effect, batchGen: batchGen),
        DelayedRemoteAudio() => _scheduleDelayedReplay(effect),
        StopAudio() => _stopAudio(),
        UpdateRetryTimer(:final policy) => _applyRetryTimer(policy),
        _ => null,
      };

  /// The effects that move focus, edit the input or persist the QSO.
  Future<void>? _stateEffect(QsoEffect effect, {int? batchGen}) =>
      switch (effect) {
        MoveFocus(:final target) => _moveFocus(target),
        ClearInput() => _clearInput(),
        CommitQso() => _trackWrite(_commitQso(effect)),
        AdvanceAfterSignOff() => _advanceAfterSignOff(effect),
        AbandonAndFetchNext() => _abandonAndFetchNext(
          effect,
          batchGen: batchGen,
        ),
        _ => null,
      };

  /// Stops all audio and invalidates every pending transmission completion.
  Future<void> _trackWrite(Future<void> write) {
    _pendingWrites.add(write);
    unawaited(write.whenComplete(() => _pendingWrites.remove(write)));
    return write;
  }

  Future<void> _stopAudio() async {
    _txGeneration++;
    _audioPlayer.resetStream();
  }

  Future<void> _moveFocus(QsoFocusTarget target) async {
    if (target == QsoFocusTarget.exchange) {
      _inputHandler.requestFocusExchange();
    }
  }

  Future<void> _clearInput() async {
    _inputHandler.clear();
  }

  /// Arms or cancels the listening timeout that asks the caller to repeat.
  Future<void> _applyRetryTimer(RetryTimerPolicy policy) async {
    _retryArmed = policy == RetryTimerPolicy.arm;
    if (_retryArmed) {
      _armRetryTimer();
    } else {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
  }

  @override
  void _armRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = _retryTimerFactory(_retryTimeout, () {
      _retryTimer = null;
      if (_disposed || _isPaused) {
        return;
      }
      unawaited(_dispatch(EvtIdleTimeout()));
    });
  }

  /// Typing must not be interrupted by an automatic re-send, so an edit
  /// restarts the timeout instead of letting it fire mid-copy.
  void _onInputChanged() {
    if (_disposed || _isPaused) {
      return;
    }
    // Typing a new guess must silence a pending full-group replay; the new key
    // press will decide again from scratch.
    _cancelDelayedReplay();
    if (!_retryArmed) {
      return;
    }
    _armRetryTimer();
  }

  /// Drops the pending no-match replay and makes every in-flight copy of it
  /// observe that it was superseded. Returns whether an unmatched readback
  /// request was active.
  @override
  bool _cancelDelayedReplay({String reason = 'superseded'}) {
    final key = _unmatchedReplayKey;
    final request = _delayedReplayRequest;
    if (key != null) {
      _logUnmatched(
        'cancelled',
        key,
        (round: key.$1, request: request),
        details: (reason: reason, extra: const <String, Object?>{}),
      );
    }
    _unmatchedReplayKey = null;
    _delayedReplayRequest++;
    _delayedReplayTimer?.cancel();
    _delayedReplayTimer = null;
    return key != null;
  }
}

extension ContestHandlerWriteFlush on ContestHandlerBase {
  /// Waits for every QSO write that has already started.
  Future<void> flushPendingWrites() async {
    while (_pendingWrites.isNotEmpty) {
      await Future.wait(_pendingWrites.toList());
    }
  }
}
