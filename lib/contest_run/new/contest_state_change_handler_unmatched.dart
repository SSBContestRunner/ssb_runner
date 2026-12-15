part of 'contest_state_change_handler.dart';

typedef _UnmatchedToken = ({int request, _UnmatchedKey key});

/// Handles the unmatched-Enter callsign readback and coalesced replay.
mixin _UnmatchedReplayRunner on ContestHandlerBase {
  bool _isUnmatchedReplayValid(int request, _UnmatchedKey key) {
    if (_disposed || _isPaused) {
      return false;
    }
    return request == _delayedReplayRequest &&
        _unmatchedReplayKey == key &&
        key.$1 == _roundGeneration;
  }

  @override
  void _logUnmatched(
    String stage,
    _UnmatchedKey? key,
    ({int round, int request}) meta, {
    ({String? reason, Map<String, Object?> extra}) details = const (
      reason: null,
      extra: <String, Object?>{},
    ),
  }) {
    log.debug(
      'unmatched call replay',
      tag: 'contest.replay',
      fields: <String, Object?>{
        'stage': stage,
        'round': meta.round,
        'request': meta.request,
        if (key != null) ...{
          'editRevision': key.$2,
          'call': key.$3,
          'exchange': key.$4,
        },
        if (details.reason != null) 'reason': details.reason,
        ...details.extra,
      },
    );
  }

  /// Synchronously validates and registers one unmatched Enter readback.
  ///
  /// Must run before the old cancellation logic: an identical draft is
  /// coalesced while the request is still valid in any stage; a different
  /// draft first invalidates the old request and then starts a fresh one.
  @override
  void _acceptUnmatchedCallThenReplay(SendUnmatchedCallThenReplay effect) {
    final snapshot = effect.input;
    final round = _roundGeneration;
    final key = (
      round,
      snapshot.editRevision,
      snapshot.call,
      snapshot.exchange,
    );
    if (!_canAcceptUnmatched(snapshot, round, key)) {
      return;
    }
    final currentRequest = _delayedReplayRequest;
    if (_unmatchedReplayKey == key &&
        _isUnmatchedReplayValid(currentRequest, key)) {
      _logUnmatched('coalesced', key, (round: round, request: currentRequest));
      return;
    }

    // A different value key (or an older timer-only replay) is superseded.
    _cancelDelayedReplay(reason: 'replaced');
    final request = _delayedReplayRequest;
    _unmatchedReplayKey = key;
    // Hold the 10 s listening timeout while our readback and the replay that
    // follows it run; it is restored when this request settles or is cancelled.
    _retryTimer?.cancel();
    _retryTimer = null;
    _logUnmatched('accepted', key, (round: round, request: request));

    final generation = ++_txGeneration;
    unawaited(
      _runUnmatchedCallThenReplay(effect, (
        request: request,
        key: key,
      ), generation),
    );
  }

  bool _canAcceptUnmatched(
    InputSnapshot snapshot,
    int round,
    _UnmatchedKey key,
  ) {
    if (_disposed || _isPaused) {
      _logUnmatched(
        'cancelled',
        key,
        (round: round, request: _delayedReplayRequest),
        details: (
          reason: _disposed ? 'disposed' : 'paused',
          extra: const <String, Object?>{},
        ),
      );
      return false;
    }
    if (snapshot.editRevision != _inputHandler.editRevision) {
      _logUnmatched(
        'cancelled',
        key,
        (round: round, request: _delayedReplayRequest),
        details: (reason: 'staleSnapshot', extra: const <String, Object?>{}),
      );
      return false;
    }
    return true;
  }

  Future<void> _runUnmatchedCallThenReplay(
    SendUnmatchedCallThenReplay effect,
    _UnmatchedToken token,
    int generation,
  ) async {
    bool isValid() => _isUnmatchedReplayValid(token.request, token.key);
    final outcome = await _queueMyAudio(
      spec: MyHisCall(call: effect.input.call),
      generation: generation,
      guard: (isStillValid: isValid, checkPaused: true),
      logFields: {'round': token.key.$1, 'request': token.request},
    );
    if (outcome == _MyAudioOutcome.stale) {
      return;
    }
    if (outcome == _MyAudioOutcome.failed || outcome == _MyAudioOutcome.empty) {
      if (!isValid()) {
        return;
      }
      _releaseUnmatchedReplay(
        token,
        stage: 'cancelled',
        reason: outcome == _MyAudioOutcome.failed
            ? 'composeFailed'
            : 'emptyPcm',
      );
      return;
    }
    if (!isValid()) {
      return;
    }
    _logUnmatched('callQueued', token.key, (
      round: token.key.$1,
      request: token.request,
    ));
    unawaited(_watchUnmatchedCallFinished(effect, token));
  }

  /// Waits off the command queue until our readback really finished, then
  /// starts the single 500 ms hold before the whole-group replay.
  Future<void> _watchUnmatchedCallFinished(
    SendUnmatchedCallThenReplay effect,
    _UnmatchedToken token,
  ) async {
    bool isValid() => _isUnmatchedReplayValid(token.request, token.key);
    await _waitAudioNotPlaying();
    if (!isValid()) {
      return;
    }
    _logUnmatched('callFinished', token.key, (
      round: token.key.$1,
      request: token.request,
    ));
    final replay = effect.replay;
    _startDelayedReplayTimer(
      replay,
      isValid,
      hooks: (
        onTimerFired: () => _logUnmatched('loading', token.key, (
          round: token.key.$1,
          request: token.request,
        )),
        onValidFinished: (succeeded) => _releaseUnmatchedReplay(
          token,
          stage: 'finished',
          reason: succeeded ? null : 'loadFailed',
        ),
      ),
    );
    _logUnmatched(
      'scheduled',
      token.key,
      (round: token.key.$1, request: token.request),
      details: (reason: null, extra: {'delayMs': replay.delay.inMilliseconds}),
    );
  }

  /// Releases a still-valid unmatched request and restores the 10 s retry
  /// timer exactly once. Invalid (superseded) requests do nothing, so an old
  /// finally can never clear a newer key or override a newer timer decision.
  void _releaseUnmatchedReplay(
    _UnmatchedToken token, {
    required String stage,
    String? reason,
  }) {
    if (!_isUnmatchedReplayValid(token.request, token.key)) {
      return;
    }
    _logUnmatched(
      stage,
      token.key,
      (round: token.key.$1, request: token.request),
      details: (reason: reason, extra: const <String, Object?>{}),
    );
    _unmatchedReplayKey = null;
    _delayedReplayRequest++;
    _delayedReplayTimer?.cancel();
    _delayedReplayTimer = null;
    if (_retryArmed && !_isPaused && !_disposed) {
      _armRetryTimer();
    }
  }
}
