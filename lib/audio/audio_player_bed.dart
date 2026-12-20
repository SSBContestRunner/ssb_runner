part of 'audio_player.dart';

/// Upper bound for the first-question sync gate. A failed or pathologically
/// slow render must never delay the answer beyond this.
const Duration _bedSyncTimeout = Duration(milliseconds: 300);

/// Fade-in applied when the bed first becomes audible, instead of a step.
const Duration _bedFadeIn = Duration(milliseconds: 150);

/// Very short ramp used when the bed starts together with the first question:
/// the operator should hear the full receiver floor from the first sample,
/// but an abrupt step would still click.
const Duration _bedFadeInSync = Duration(milliseconds: 40);

/// Receiver-floor build, start and progressive upgrade.
extension _AudioPlayerBed on AudioPlayer {
  /// Clears every bed field for a new training profile.
  void _resetBedState() {
    _noiseBedPcm = null;
    _bedVolume = 0;
    _bedBuildGeneration++;
    _bedRunning = false;
    _bedRenderMs = 0;
    _fadeInMs = 0;
    _bedOffMainThread = false;
    _lastDspMs = 0;
    _preparedDspMs = 0;
    _bedReady = null;
    _bedSyncDone = false;
    _bedGatePending = false;
    _bedSyncWaitMs = 0;
    _bedPrewarmHit = false;
    _bedPreArmAttempted = false;
    _bedPreArmed = false;
    _bedRetryNeeded = false;
    _bedStage = 'full';
    _bedClock
      ..stop()
      ..reset();
  }

  /// Clears the per-run bed flags when playback starts.
  void _resetBedForStart() {
    _bedRunning = false;
    _bedClock
      ..stop()
      ..reset();
    _bedReady = null;
    _bedSyncDone = false;
    _bedGatePending = false;
    _bedSyncWaitMs = 0;
    _bedPrewarmHit = false;
    _bedPreArmAttempted = false;
    _bedPreArmed = false;
    _bedRetryNeeded = false;
    _bedStage = 'full';
  }

  /// Invalidates the bed and stops it when playback stops.
  void _resetBedForStop() {
    _bedBuildGeneration++;
    _bedWanted = false;
    _bedRunning = false;
    _bedReady = null;
    _bedGatePending = false;
    _bedSyncDone = false;
    _bedRetryNeeded = false;
    _requestStartedAt = null;
    _bedClock
      ..stop()
      ..reset();
    _engine.setNoiseBedPaused(paused: false);
    // The uploaded source stays hot inside the engine so a replay or the next
    // run can start the floor without paying the upload again.
    unawaited(_engine.stopNoiseBed().catchError((_) {}));
  }

  /// Starts the bed when one is wanted and the engine is ready.
  ///
  /// Renders lazily: the first call kicks the off-thread render, later calls
  /// start the already-rendered buffer (or retry a failed engine start). The
  /// session and the profile are read here, together with [_bedWanted], because
  /// only this guard can observe a half-installed profile.
  void _ensureNoiseBed() {
    final profile = _trainingProfile;
    final session = _channelSession;
    if (profile == null || session == null) {
      return;
    }
    if (_paused || !_bedWanted || _bedRunning || !profile.hasEnvironmentBed) {
      return;
    }
    if (_bedStartingGeneration == _bedBuildGeneration ||
        !_engine.isInitialized) {
      return;
    }
    _preArmNoiseBed();
    unawaited(_startNoiseBed(profile, session));
  }

  /// Uploads the prewarmed bed without playing it, so the RUN tap only pays for
  /// `play()` (design §2.1.2).
  void _preArmNoiseBed() {
    if (_bedPreArmAttempted) return;
    final profile = _trainingProfile;
    if (profile == null) return;
    final prepared = _prewarmer?.preparedFor(
      profile.resolved,
      profile.audioSeed,
    );
    if (prepared == null || prepared.pcm.isEmpty) return;
    _bedPreArmAttempted = true;
    _uploadPreparedBed(prepared);
  }

  void _uploadPreparedBed(PreparedNoiseBed prepared) {
    unawaited(
      _engine
          .preloadNoiseBed(prepared.pcm)
          .then((ready) => _bedPreArmed = ready)
          .catchError((_) => false),
    );
  }

  Future<void> _startNoiseBed(
    AudioTrainingProfile profile,
    SsbChannelSession session,
  ) async {
    final generation = _bedBuildGeneration;
    _bedStartingGeneration = generation;
    final ready = _bedReady ??= Completer<void>();
    try {
      final pcm = await _bedPcmFor(session, profile, generation);
      if (pcm == null) {
        return;
      }
      if (!_bedWanted || _stopped || _trainingProfile != profile) {
        return;
      }

      // Start silent: a received signal may have begun during the render, and
      // an abrupt hiss step is audible. The fade-in lands on the calibrated
      // level unless our own transmission is active, in which case the bed
      // stays muted until [_releaseBed].
      final uploadWatch = Stopwatch()..start();
      final started = await _engine.startNoiseBed(pcm);
      uploadWatch.stop();
      await _onBedStarted((
        started: started,
        profile: profile,
        generation: generation,
        bytes: pcm.lengthInBytes,
        uploadMs: uploadWatch.elapsedMilliseconds,
      ));
    } finally {
      _finishBedBuild(generation, ready);
    }
  }

  /// Resolves the PCM to start, or null when this build gave up or already
  /// started a progressive intro bed.
  Future<Uint8List?> _bedPcmFor(
    SsbChannelSession session,
    AudioTrainingProfile profile,
    int generation,
  ) async {
    final cached = _noiseBedPcm;
    if (cached != null) {
      return cached;
    }

    final prepared = _prewarmer?.preparedFor(
      profile.resolved,
      profile.audioSeed,
    );
    if (prepared != null && prepared.pcm.isNotEmpty) {
      return _preparedBedPcm(session, prepared);
    }
    if (!_noiseBedRenderer.rendersOffMainThread) {
      // A full 30 s main-thread render cannot fit the first-question gate:
      // start the short intro now and upgrade in the background.
      await _startProgressiveBed(profile, session, generation);
      return null;
    }
    final rendered = await _renderBed(session, profile, generation);
    if (rendered == null) {
      return null;
    }
    return _renderedBedPcm(session, rendered);
  }

  Uint8List _preparedBedPcm(
    SsbChannelSession session,
    PreparedNoiseBed prepared,
  ) {
    final volume = session.resolvedBedVolumeWith(prepared.rms);
    _bedPrewarmHit = true;
    _bedOffMainThread = prepared.offMainThread;
    _bedRenderMs = 0;
    _storeBed(prepared.pcm, volume);
    return prepared.pcm;
  }

  Uint8List _renderedBedPcm(
    SsbChannelSession session,
    ({Uint8List pcm, double rms, bool offMainThread, int elapsedMs}) rendered,
  ) {
    final volume = session.resolvedBedVolumeWith(rendered.rms);
    _bedOffMainThread = rendered.offMainThread;
    _bedRenderMs = rendered.elapsedMs;
    _storeBed(rendered.pcm, volume);
    return rendered.pcm;
  }

  Future<({Uint8List pcm, double rms, bool offMainThread, int elapsedMs})?>
  _renderBed(
    SsbChannelSession session,
    AudioTrainingProfile profile,
    int generation,
  ) async {
    final stopwatch = Stopwatch()..start();
    try {
      final rendered = await _noiseBedRenderer.render(
        session.simConfig,
        session.bedDuration,
        isAudioActive: _hasQueuedAudio,
      );
      stopwatch.stop();
      if (generation != _bedBuildGeneration ||
          _stopped ||
          _trainingProfile != profile) {
        // A profile switch arrived while this render was running; the newer
        // profile still wants a bed, so schedule its render once this attempt
        // releases the `_bedStarting` flag.
        if (_bedWanted && !_stopped && _trainingProfile != null) {
          _bedRetryNeeded = true;
        }
        return null;
      }
      return (
        pcm: rendered.pcm,
        rms: rendered.rms,
        offMainThread: rendered.offMainThread,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } on Object catch (error, stackTrace) {
      // Keep the session running without a floor instead of failing all audio;
      // the next pump retries the render.
      log.warn(
        'noise bed render failed',
        tag: 'audio.bed',
        error: CaughtError(error, stackTrace),
      );
      _bedWanted = false;
      return null;
    }
  }

  Future<void> _startProgressiveBed(
    AudioTrainingProfile profile,
    SsbChannelSession session,
    int generation,
  ) async {
    final watch = Stopwatch()..start();
    NoiseBedRenderResult fast;
    try {
      fast = await _noiseBedRenderer.render(
        session.simConfig,
        fastBedDuration,
        isAudioActive: _hasQueuedAudio,
      );
    } on Object catch (error, stackTrace) {
      log.warn(
        'noise bed fast intro failed',
        tag: 'audio.bed',
        error: CaughtError(error, stackTrace),
      );
      _bedWanted = false;
      return;
    }
    watch.stop();
    if (generation != _bedBuildGeneration ||
        _stopped ||
        _trainingProfile != profile) {
      if (_bedWanted && !_stopped && _trainingProfile != null) {
        _bedRetryNeeded = true;
      }
      return;
    }

    _bedStage = 'fast_intro';
    _bedRenderMs = watch.elapsedMilliseconds;
    _bedOffMainThread = fast.offMainThread;
    final volume = session.resolvedBedVolumeWith(fast.rms);
    _storeBed(fast.pcm, volume);

    final uploadWatch = Stopwatch()..start();
    final started = await _engine.startNoiseBed(fast.pcm);
    uploadWatch.stop();
    final ok = await _onBedStarted((
      started: started,
      profile: profile,
      generation: generation,
      bytes: fast.pcm.lengthInBytes,
      uploadMs: uploadWatch.elapsedMilliseconds,
    ));
    if (!ok) {
      return;
    }
    unawaited(_upgradeToFullBed(profile, session, generation));
  }

  /// Clears this build's flags, releases the gate and schedules a retry.
  void _finishBedBuild(int generation, Completer<void> ready) {
    // Only clear the flag this build owns: a newer generation may already be
    // building its own bed and must not be unblocked or have its completer
    // completed by a stale attempt.
    if (_bedStartingGeneration == generation) {
      _bedStartingGeneration = null;
    }
    if (!ready.isCompleted) {
      ready.complete();
    }
    if (_bedRetryNeeded && _wantsBedRetry()) {
      _bedRetryNeeded = false;
      _ensureNoiseBed();
    }
  }

  bool _wantsBedRetry() =>
      _bedWanted && !_stopped && !_paused && _engine.isInitialized;
}
