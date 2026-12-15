part of 'audio_player.dart';

/// The receiver floor is constant while signals are received; only the
/// operator's own transmission mutes it (the receiver is switched off).
const Duration _bedDuckAttack = Duration(milliseconds: 30);

const Duration _bedDuckRelease = Duration(milliseconds: 350);

const double _ownSignalDuck = 0;

/// Bed activation, progressive upgrade and per-segment ducking.
extension _AudioPlayerBedCompletion on AudioPlayer {
  /// Whether [generation]/[profile] still own the bed.
  bool _isCurrentBuild(int generation, AudioTrainingProfile profile) =>
      generation == _bedBuildGeneration &&
      !_stopped &&
      _trainingProfile == profile;

  Future<bool> _onBedStarted(
    ({
      bool started,
      AudioTrainingProfile profile,
      int generation,
      int bytes,
      int uploadMs,
    })
    start,
  ) async {
    if (!_isCurrentBuild(start.generation, start.profile) || !_bedWanted) {
      _abandonBedStart(started: start.started);
      return false;
    }
    // On failure keep `_bedWanted` set and retry on the next pump.
    _bedWanted = !start.started;
    if (!start.started) {
      return false;
    }

    _activateBed();
    _logBedStarted(bytes: start.bytes, uploadMs: start.uploadMs);
    return true;
  }

  /// Discards a start that a stop, a profile switch or a reset superseded.
  void _abandonBedStart({required bool started}) {
    if (started && (_stopped || _trainingProfile == null)) {
      unawaited(_engine.stopNoiseBed().catchError((_) {}));
    }
    if (!_stopped && _bedWanted && _trainingProfile != null) {
      _bedRetryNeeded = true;
    }
  }

  void _activateBed() {
    _bedRunning = true;
    _bedClock
      ..stop()
      ..reset();
    if (_paused) {
      _engine.setNoiseBedPaused(paused: true);
      return;
    }
    _bedClock.start();
    if (isMePlaying()) {
      return;
    }
    // Starting inside the first-question gate uses a very short ramp so the
    // full floor is audible from the first millisecond.
    final fade = _bedSyncDone ? _bedFadeIn : _bedFadeInSync;
    _fadeInMs = fade.inMilliseconds;
    _engine.fadeNoiseBedVolume(_bedVolume, fade);
  }

  Future<void> _upgradeToFullBed(
    AudioTrainingProfile profile,
    SsbChannelSession session,
    int generation,
  ) async {
    final watch = Stopwatch()..start();
    final full = await _renderFullBed(session);
    if (full == null) {
      return;
    }
    watch.stop();
    if (!_isCurrentBuild(generation, profile) || !_bedRunning) {
      return;
    }

    final volume = session.resolvedBedVolumeWith(full.rms);
    // Never let the upgrade leak the floor while the operator transmits.
    final target = isMePlaying() ? _ownSignalDuck : volume;
    final upgraded = await _engine.upgradeNoiseBed(full.pcm, volume: target);
    if (!upgraded || !_isCurrentBuild(generation, profile)) {
      return;
    }
    _applyUpgradedBed(full, volume, watch.elapsedMilliseconds);
  }

  Future<NoiseBedRenderResult?> _renderFullBed(
    SsbChannelSession session,
  ) async {
    try {
      return await _noiseBedRenderer.render(
        session.simConfig,
        session.bedDuration,
        isAudioActive: _hasQueuedAudio,
      );
    } on Object catch (error, stackTrace) {
      log.warn(
        'noise bed full render failed after fast intro',
        tag: 'audio.bed',
        error: CaughtError(error, stackTrace),
      );
      return null;
    }
  }

  void _applyUpgradedBed(
    NoiseBedRenderResult full,
    double volume,
    int renderMs,
  ) {
    _storeBed(full.pcm, volume);
    _bedRenderMs = renderMs;
    _bedStage = 'upgraded';
    if (_paused) {
      _engine.setNoiseBedPaused(paused: true);
    }
    _logBedUpgraded(bytes: full.pcm.lengthInBytes);
  }

  void _storeBed(Uint8List pcm, double volume) {
    _noiseBedPcm = pcm;
    _bedVolume = volume;
  }

  /// Applies the receiver state for a segment that is about to start.
  ///
  /// A received signal does *not* duck the floor: a real AGC reduces signal and
  /// noise together, so the SNR stays put. It does restore the idle level,
  /// which matters when the previous segment was our own transmission.
  /// Transmitting mutes the receiver, so the operator's own audio still takes
  /// the floor to zero.
  void _applyBedFor({required bool isMyAudio}) {
    final profile = _trainingProfile;
    if (profile == null) {
      return;
    }
    _engine.fadeNoiseBedVolume(
      isMyAudio ? _ownSignalDuck : _bedVolume,
      _bedDuckAttack,
    );
  }

  /// Releases the floor back to the idle level after a transmission.
  void _releaseBed() {
    final profile = _trainingProfile;
    if (profile == null) {
      return;
    }
    _engine.fadeNoiseBedVolume(_bedVolume, _bedDuckRelease);
  }

  void _logBedStarted({required int bytes, required int uploadMs}) {
    log.info(
      'noise bed ready',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'bedRenderMs': _bedRenderMs,
        'worker': _bedOffMainThread,
        'workerPersistent': _bedOffMainThread,
        'bedStage': _bedStage,
        'bedPrewarmHit': _bedPrewarmHit,
        'bedPreArmed': _bedPreArmed,
        'bedSyncWaitMs': _bedSyncWaitMs,
        'bedInitMs': _bedInitMs,
        'fadeInMs': _fadeInMs,
        'bedUploadMs': uploadMs,
        'bytes': bytes,
      },
    );
  }

  void _logBedUpgraded({required int bytes}) {
    log.info(
      'noise bed ready',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'bedRenderMs': _bedRenderMs,
        'worker': _bedOffMainThread,
        'workerPersistent': _bedOffMainThread,
        'bedStage': _bedStage,
        'bedPrewarmHit': _bedPrewarmHit,
        'bedPreArmed': _bedPreArmed,
        'bedInitMs': _bedInitMs,
        'fadeInMs': _bedFadeIn.inMilliseconds,
        'bytes': bytes,
      },
    );
  }
}

/// Per-segment latency instrumentation.
extension _AudioPlayerReporting on AudioPlayer {
  /// Records how long the first segment took and any audible gap between
  /// consecutive segments, so a slow device shows up in the log before users
  /// report choppy audio.
  void _logSegmentTiming(
    _PendingSegment segment, {
    required int soloudQueueMs,
  }) {
    final now = DateTime.now();
    if (!_firstSegmentLogged) {
      _logFirstSegment(segment, now, soloudQueueMs);
      return;
    }

    final last = _lastFinishedAt;
    if (last == null) {
      return;
    }
    _lastFinishedAt = null;

    final gapMs = now.difference(last).inMilliseconds;
    if (gapMs >= 50) {
      log.warn(
        'audio segment gap',
        tag: 'audio.latency',
        fields: <String, Object?>{
          'gapMs': gapMs,
          'bytes': segment.pcm.lengthInBytes,
        },
      );
    }
  }

  void _logFirstSegment(
    _PendingSegment segment,
    DateTime now,
    int soloudQueueMs,
  ) {
    _firstSegmentLogged = true;
    final started = _playStartedAt;
    final requested = _requestStartedAt;
    final stats = audioLoadStats();
    log.info(
      'first audio segment ready',
      tag: 'audio.latency',
      fields: <String, Object?>{
        if (started != null)
          'sinceStartMs': now.difference(started).inMilliseconds,
        if (requested != null)
          'totalMs': now.difference(requested).inMilliseconds,
        'dbHeaderMs': _dbHeaderMs,
        'bedInitMs': _bedInitMs,
        'bedRenderMs': _bedRenderMs,
        'bedSyncWaitMs': _bedSyncWaitMs,
        'bedPrewarmHit': _bedPrewarmHit,
        'bedPreArmed': _bedPreArmed,
        'bedStage': _bedStage,
        'assetFetchMs': stats.timings.fetchMs,
        'decodeMs': stats.timings.decodeMs,
        'cacheHitRate': stats.cacheHitRate,
        'dspMixMs': _lastDspMs,
        'soloudQueueMs': soloudQueueMs,
        'bytes': segment.pcm.lengthInBytes,
      },
    );
  }

  void _logPreparedAudio({
    required Object key,
    required int bytes,
    required int dspMs,
  }) {
    log.debug(
      'next audio prepared',
      tag: 'audio.latency',
      fields: <String, Object?>{'key': '$key', 'dspMs': dspMs, 'bytes': bytes},
    );
  }

  void _logPreparedUsed({
    required Object key,
    required int bytes,
    required int queueMs,
  }) {
    log.debug(
      'prepared next audio used',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'key': '$key',
        'queueMs': queueMs,
        'bytes': bytes,
      },
    );
  }

  void _logQueuedSegment({
    required int bytes,
    required int dspMs,
    required AudioClipOptions clip,
    required int? loadMs,
  }) {
    log.debug(
      'audio segment queued',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'loadMs': ?loadMs,
        'dspMs': dspMs,
        'bytes': bytes,
        'isMyAudio': clip.isMyAudio,
      },
    );
  }
}
