part of 'audio_player.dart';

/// Segment queue, per-segment playback and latency instrumentation.
extension _AudioPlayerSegments on AudioPlayer {
  /// Whether a segment is actually playing or queued.
  ///
  /// Unlike [AudioPlayer.isPlaying] this ignores the bed gate: while the gate
  /// waits for the floor the main thread is idle, so a chunked render must not
  /// back off.
  bool _hasQueuedAudio() => _active != null || _pending.isNotEmpty;

  /// Seconds of bed playback so far, shared with the channel simulator.
  double _elapsedSecondsSinceBedStart() =>
      _bedClock.elapsedMicroseconds / 1000000.0;

  /// Applies the receive chain once, so live queueing and the pre-synthesised
  /// next question share the exact same processing.
  Uint8List _processForQueue(Uint8List pcmData, AudioClipOptions clip) {
    final session = _channelSession;
    if (clip.isMyAudio || session == null) {
      return pcmData;
    }
    return session.processIncoming(
      pcmData,
      sessionSeconds: _elapsedSecondsSinceBedStart(),
      options: SsbIncomingOptions(
        normalize: !clip.isLevelNormalized,
        applySignalPlan: !clip.isQsbApplied,
      ),
    );
  }

  void _pump() {
    if (_paused) {
      return;
    }
    _ensureNoiseBed();
    if (_stopped || _active != null || _pending.isEmpty || _bedGatePending) {
      return;
    }

    final next = _pending.removeAt(0);
    if (_shouldGateFirstIncoming(next)) {
      _startSegmentAfterBedGate(next);
      return;
    }
    _startSegment(next);
  }

  /// Whether the next segment is the first received signal of the run and the
  /// bed has not started yet, so playback must wait a bounded time for it.
  bool _shouldGateFirstIncoming(_PendingSegment segment) {
    if (!_gateFirstSegmentOnBed || segment.isMyAudio) {
      return false;
    }
    return _isBedGateWaiting();
  }

  bool _isBedGateWaiting() =>
      !_bedSyncDone && _bedWanted && !_bedRunning && _engine.isInitialized;

  void _startSegmentAfterBedGate(_PendingSegment segment) {
    _bedGatePending = true;
    final generation = _generation;
    unawaited(_awaitBedSync(generation, segment));
  }

  /// Waits at most [_bedSyncTimeout] for the bed, then starts the first
  /// received signal. The bed may still be built for a prewarm miss, but it can
  /// never delay the answer beyond the bound (design §2.2).
  Future<void> _awaitBedSync(int generation, _PendingSegment segment) async {
    final watch = Stopwatch()..start();
    final ready = _bedReady?.future;
    if (ready != null) {
      await ready.timeout(_bedSyncTimeout, onTimeout: () {});
    }
    watch.stop();
    // Validate before touching any member: a stop or a newer stream may already
    // own the gate, and completing their waiting state here would both drop
    // this segment and unblock the new stream too early.
    if (generation != _generation || _stopped) {
      return;
    }
    _bedSyncWaitMs = watch.elapsedMilliseconds;
    _bedSyncDone = true;
    _bedGatePending = false;

    if (_paused) {
      // Keep the segment ahead of the queue; resume pumps it immediately.
      _pending.insert(0, segment);
      return;
    }
    _startSegment(segment);
  }

  void _resumeActive() {
    final active = _active;
    if (active == null) {
      return;
    }
    if (active.audioSegment.hasVoice) {
      active.audioSegment.resume();
      // Re-arm with the full timeout: the paused span must not count.
      active.watchdog = Timer(
        active.watchdogDuration,
        () => _onSegmentFinished(active.generation),
      );
      return;
    }
    // The clip ended while paused; advance instead of waiting for a voice that
    // no longer exists.
    _onSegmentFinished(active.generation);
  }

  void _startSegment(_PendingSegment segment) {
    if (!_engine.isInitialized) {
      log.warn(
        'audio engine not initialized, dropping segment',
        tag: 'audio.player',
      );
      _notifyIdleIfNeeded();
      return;
    }

    final queueWatch = Stopwatch()..start();
    final audioSegment = _allocateSegment(segment);
    queueWatch.stop();
    if (audioSegment == null) {
      _notifyIdleIfNeeded();
      return;
    }

    _logSegmentTiming(segment, soloudQueueMs: queueWatch.elapsedMilliseconds);
    final generation = _activateSegment(segment, audioSegment);
    _playSegment(audioSegment, generation);
  }

  /// Creates the engine segment, logging either failure mode; null on failure.
  AudioSegment? _allocateSegment(_PendingSegment segment) {
    try {
      final audioSegment = _engine.createSegment(segment.pcm);
      if (audioSegment == null) {
        log.warn(
          'audio engine could not create a segment, dropping it',
          tag: 'audio.player',
        );
      }
      return audioSegment;
    } on Object catch (error, stackTrace) {
      log.error(
        'failed to queue audio segment',
        tag: 'audio.player',
        error: CaughtError(error, stackTrace),
      );
      return null;
    }
  }

  /// Promotes [audioSegment] to the active slot and arms its completion paths.
  int _activateSegment(_PendingSegment segment, AudioSegment audioSegment) {
    final generation = ++_generation;
    final watchdogDuration =
        _estimateDuration(segment.pcm.lengthInBytes) + _watchdogMargin;
    final active = _ActiveSegment(
      audioSegment: audioSegment,
      isMyAudio: segment.isMyAudio,
      generation: generation,
      watchdogDuration: watchdogDuration,
    );
    _active = active;
    _applyBedFor(isMyAudio: segment.isMyAudio);

    // Listen before start() so even a very short clip cannot be missed.
    // Safety net: never leave the queue stuck if the engine fails to report the
    // voice ending.
    active
      ..finishedSubscription = audioSegment.finished.listen(
        (_) => _onSegmentFinished(generation),
      )
      ..watchdog = Timer(
        watchdogDuration,
        () => _onSegmentFinished(generation),
      );
    return generation;
  }

  void _playSegment(AudioSegment audioSegment, int generation) {
    try {
      audioSegment.start();
    } on Object catch (error, stackTrace) {
      log.error(
        'failed to play audio segment',
        tag: 'audio.player',
        error: CaughtError(error, stackTrace),
      );
      _onSegmentFinished(generation);
      return;
    }

    if (!audioSegment.hasVoice) {
      // `start()` could not allocate a voice (e.g. the active voice cap was
      // reached), so no completion event will arrive.
      log.warn(
        'audio voice could not be allocated, skipping segment',
        tag: 'audio.player',
      );
      _onSegmentFinished(generation);
    }
  }

  void _onSegmentFinished(int generation) {
    if (generation != _generation) {
      return;
    }
    // Keep the paused clip in its active slot: resuming continues it from the
    // same position. A completion while paused can only come from a race.
    if (_paused) {
      return;
    }

    final active = _active;
    _active = null;
    active?.dispose();
    _lastFinishedAt = DateTime.now();

    _pump();

    // Restore the idle floor once the queue has drained; a segment started by
    // `_pump()` has already applied its own receiver state.
    if (_active == null) {
      _releaseBed();
      _notifyIdleIfNeeded();
    }
  }

  void _reset() {
    _generation++;
    _pending.clear();
    // Release the bed gate immediately: a superseded wait must never block the
    // segments of the new stream for up to the full sync timeout.
    _bedGatePending = false;

    final active = _active;
    _active = null;
    active?.dispose(stopVoice: true);

    if (!_stopped) {
      _releaseBed();
    }
    _notifyIdleIfNeeded();
  }

  void _notifyIdleIfNeeded() {
    if (isPlaying()) {
      return;
    }
    final completer = _idleCompleter;
    _idleCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}

/// The app's audio is 16-bit mono PCM at 24 kHz.
Duration _defaultEstimateDuration(int byteLength) {
  final sampleCount = byteLength ~/ 2;
  return Duration(microseconds: sampleCount * 1000000 ~/ 24000);
}

class _PendingSegment {
  const new(this.pcm, this.isMyAudio);

  final Uint8List pcm;
  final bool isMyAudio;
}

class _PreparedSegment {
  const new({required this.key, required this.pcm, required this.isMyAudio});

  final Object key;
  final Uint8List pcm;
  final bool isMyAudio;
}

class _ActiveSegment {
  new({
    required this.audioSegment,
    required this.isMyAudio,
    required this.generation,
    required this.watchdogDuration,
  });

  final AudioSegment audioSegment;
  final bool isMyAudio;
  final int generation;
  final Duration watchdogDuration;

  Timer? watchdog;
  StreamSubscription<void>? finishedSubscription;

  void dispose({bool stopVoice = false}) {
    watchdog?.cancel();
    watchdog = null;

    unawaited(finishedSubscription?.cancel());
    finishedSubscription = null;

    if (stopVoice) {
      unawaited(audioSegment.stop().catchError((_) {}));
    }

    unawaited(audioSegment.dispose().catchError((_) {}));
  }
}
