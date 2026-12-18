part of 'contest_state_change_handler.dart';

/// One remote clip to play, with the voice it belongs to.
class _ClipRequest {
  const new({
    required this.playType,
    required this.voice,
    this.resetStream = false,
    this.usePrepared = true,
  });

  final AudioPlayType playType;
  final RemoteVoice voice;

  /// Whether the clip replaces whatever is audible instead of queueing.
  final bool resetStream;

  /// Whether a pre-synthesised next question may be consumed for this clip.
  final bool usePrepared;
}

/// Transmits our own audio and plays the incoming one.
mixin _Transmitter on ContestHandlerBase {
  /// Enqueues one of our transmissions and returns its generation.
  ///
  /// Composition is awaited, but playback is not: the caller continues with the
  /// rest of the effect list (clear, commit, prefetch) while the clip plays. A
  /// completion callback, if any, is observed off the critical path.
  @override
  Future<int> _playMyAudio(PlayMyAudio effect) async {
    final generation = ++_txGeneration;
    log.debug(
      'transmission started',
      tag: 'contest.tx',
      fields: <String, Object?>{
        'txGen': generation,
        'spec': effect.spec.runtimeType.toString(),
        'postDelayMs': effect.postDelay.inMilliseconds,
      },
    );

    final outcome = await _queueMyAudio(
      spec: effect.spec,
      generation: generation,
      guard: (isStillValid: () => true, checkPaused: false),
      logFields: {'txGen': generation},
    );
    if (outcome == _MyAudioOutcome.failed || outcome == _MyAudioOutcome.stale) {
      return generation;
    }

    final onComplete = effect.onComplete;
    if (onComplete != null) {
      unawaited(
        _watchTxCompletion(
          generation: generation,
          postDelay: effect.postDelay,
          onComplete: onComplete,
        ),
      );
    }
    return generation;
  }

  /// Composes [spec] and enqueues it as our own transmission.
  ///
  /// Shared by normal transmissions and the unmatched Enter readback. Callers
  /// bind the transaction generation before composing and re-check it after
  /// the await, so a stop, pause, dispose or newer request can never enqueue
  /// stale audio.
  @override
  Future<_MyAudioOutcome> _queueMyAudio({
    required MyAudioSpec spec,
    required int generation,
    required _TxQueueGuard guard,
    Map<String, Object?> logFields = const <String, Object?>{},
  }) async {
    if (guard.checkPaused &&
        (_disposed || _isPaused || !guard.isStillValid())) {
      return _MyAudioOutcome.stale;
    }
    final loadWatch = Stopwatch()..start();
    final pcm = await _composeMyAudioSafe(spec, logFields);
    if (pcm == null) {
      return _MyAudioOutcome.failed;
    }
    if (_isTxQueueStale(generation, guard)) {
      return _MyAudioOutcome.stale;
    }
    if (pcm.isEmpty) {
      log.debug(
        'my audio empty',
        tag: 'contest.state',
        fields: {...logFields, 'spec': spec.runtimeType.toString()},
      );
    }

    _audioPlayer.addAudioData(
      pcm,
      isResetCurrentStream: true,
      loadMs: loadWatch.elapsedMilliseconds,
      clip: const AudioClipOptions(isMyAudio: true),
    );
    return pcm.isEmpty ? _MyAudioOutcome.empty : _MyAudioOutcome.queued;
  }

  Future<Uint8List?> _composeMyAudioSafe(
    MyAudioSpec spec,
    Map<String, Object?> logFields,
  ) async {
    try {
      return await _myAudioComposer.compose(spec);
    } on Object catch (error, stackTrace) {
      // Audio is presentation only: a failed clip must never block the QSO.
      log.error(
        'Failed to compose my audio',
        tag: 'contest.state',
        fields: {...logFields, 'spec': spec.runtimeType.toString()},
        error: CaughtError(error, stackTrace),
      );
      return null;
    }
  }

  bool _isTxQueueStale(int generation, _TxQueueGuard guard) {
    if (_disposed || generation != _txGeneration || !guard.isStillValid()) {
      return true;
    }
    return guard.checkPaused && _isPaused;
  }

  /// Waits for one transmission to finish, then routes its completion event.
  ///
  /// Runs off the effect loop so a long clip never delays the mandatory effects
  /// that follow it. Any stop, Esc or newer transmission bumps the generation
  /// and silently cancels this watcher.
  Future<void> _watchTxCompletion({
    required int generation,
    required Duration postDelay,
    required QsoCommand onComplete,
  }) async {
    await _waitAudioNotPlaying();
    if (_disposed || generation != _txGeneration) {
      return;
    }
    if (postDelay > Duration.zero) {
      await Future<void>.delayed(postDelay);
      await _waitUntilResumed();
      if (_disposed || generation != _txGeneration) {
        return;
      }
    }
    if (_disposed) {
      return;
    }
    await _dispatch(onComplete);
  }

  @override
  Future<void> _playRemoteAudio(PlayRemoteAudio effect, {int? batchGen}) async {
    if (batchGen != null && batchGen != _txGeneration) {
      return;
    }
    final generation = batchGen ?? _txGeneration;
    final roundGeneration = _roundGeneration;
    try {
      await _playRemote(
        _ClipRequest(
          playType: effect.playType,
          voice: effect.voice,
          resetStream: effect.resetStream,
        ),
        () =>
            !_disposed &&
            generation == _txGeneration &&
            roundGeneration == _roundGeneration,
        roundGeneration: roundGeneration,
      );
    } on Object catch (error, stackTrace) {
      log.error(
        'Failed to play state change audio',
        tag: 'contest.state',
        fields: {'to': effect.playType.runtimeType.toString()},
        error: CaughtError(error, stackTrace),
      );
    }
  }

  /// Schedules the one replay a no-match decision is allowed to own.
  @override
  Future<void> _scheduleDelayedReplay(DelayedRemoteAudio effect) async {
    final hadUnmatched = _cancelDelayedReplay();
    if (hadUnmatched && _retryArmed && !_isPaused && !_disposed) {
      _armRetryTimer();
    }
    final request = _delayedReplayRequest;
    final round = _roundGeneration;

    bool isValid() =>
        !_disposed &&
        !_isPaused &&
        request == _delayedReplayRequest &&
        round == _roundGeneration;

    _startDelayedReplayTimer(effect, isValid);
  }

  /// Starts the single 500 ms timer for an already established request.
  ///
  /// The unmatched Enter path calls this only after that request's own
  /// readback finished, so it never cancels or restarts itself.
  @override
  void _startDelayedReplayTimer(
    DelayedRemoteAudio effect,
    bool Function() isValid, {
    _DelayedReplayHooks hooks = const (
      onTimerFired: null,
      onValidFinished: null,
    ),
  }) {
    _delayedReplayTimer?.cancel();
    _delayedReplayTimer = _delayedReplayTimerFactory(effect.delay, () {
      _delayedReplayTimer = null;
      if (!isValid()) {
        return;
      }
      hooks.onTimerFired?.call();
      unawaited(
        _playDelayedReplay(
          effect,
          isValid,
          onValidFinished: hooks.onValidFinished,
        ),
      );
    });
  }

  Future<void> _playDelayedReplay(
    DelayedRemoteAudio effect,
    bool Function() isValid, {
    void Function(bool succeeded)? onValidFinished,
  }) async {
    final roundGeneration = _roundGeneration;
    await _waitUntilResumed();
    if (!isValid()) {
      return;
    }
    var succeeded = true;
    try {
      await _playRemote(
        _ClipRequest(
          playType: effect.playType,
          voice: effect.voice,
          resetStream: true,
          usePrepared: false,
        ),
        isValid,
        roundGeneration: roundGeneration,
      );
    } on Object catch (error, stackTrace) {
      succeeded = false;
      log.error(
        'Failed to play the delayed replay',
        tag: 'contest.state',
        fields: {'to': effect.playType.runtimeType.toString()},
        error: CaughtError(error, stackTrace),
      );
    }
    if (!isValid()) {
      return;
    }
    if (onValidFinished != null) {
      onValidFinished(succeeded);
      return;
    }
    if (!_retryArmed) {
      return;
    }
    // The replay restarts the listening window, so a quiet round does not
    // repeat 10 s after the decision but 10 s after the replay.
    _armRetryTimer();
  }

  /// Renders one remote clip and queues it if it is still wanted.
  Future<void> _playRemote(
    _ClipRequest request,
    bool Function() isStillValid, {
    int roundGeneration = 0,
  }) async {
    if (request.usePrepared && await _consumePrepared(request, isStillValid)) {
      return;
    }

    final loadWatch = Stopwatch()..start();
    final rendered = await _remoteVoice.render(
      request.playType,
      request.voice.targetCall,
      options: (
        accentDirOverride: request.voice.accentDir,
        pileupAccents: request.voice.pileupAccents,
        roundGeneration: roundGeneration,
      ),
    );
    // A load can outlive the transmission it belongs to: re-check right before
    // queueing, so a remote clip loaded during Esc is dropped instead of
    // playing over the next state.
    if (rendered == null || !isStillValid()) {
      return;
    }
    _audioPlayer.addAudioData(
      rendered.pcm,
      isResetCurrentStream: request.resetStream,
      loadMs: loadWatch.elapsedMilliseconds,
      clip: rendered.clip,
    );
  }

  /// Plays the pre-synthesised next question when this clip is exactly it.
  ///
  /// Returns true when the caller must not render it again, either because the
  /// prepared audio played or because the attempt was superseded.
  Future<bool> _consumePrepared(
    _ClipRequest request,
    bool Function() isStillValid,
  ) async {
    // The next question may already be fully synthesised from the previous
    // sign-off window. Only a registered task can reuse it, so a run without
    // pre-synthesis never builds a key (and never resolves accents here).
    final task = _preparedAudioTask;
    if (task == null) {
      return false;
    }
    final preparedKey = _preparedKeyForPlayType(
      request.playType,
      request.voice.pileupAccents,
      request.voice.accentDir,
    );
    if (preparedKey != task.key) {
      return false;
    }
    _preparedAudioTask = null;
    final ready = await task.ready;
    if (_disposed || !isStillValid()) {
      return true;
    }
    if (ready && _audioPlayer.addPreparedAudio(task.key)) {
      return true;
    }
    // A failed preparation falls back to the normal path; make sure the
    // half-filled slot cannot be consumed later.
    _audioPlayer.clearPreparedAudio(task.key);
    return false;
  }
}
