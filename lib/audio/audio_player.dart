import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Plays short PCM segments sequentially.
///
/// Segments added with `isResetCurrentStream: false` are queued and played
/// after the current one; `isResetCurrentStream: true` interrupts and replaces
/// the queue. Completion is driven by [AudioSegment.finished] instead of by
/// polling buffer sizes or stream time. That matters because flutter_soloud
/// 5.x parks the output device after 500 ms without an active voice, which used
/// to freeze the old time-based "still playing" check and stall the state
/// machine.
class AudioPlayer {
  AudioPlayer({
    AudioEngine? engine,
    Duration Function(int byteLength)? estimateDuration,
    this._watchdogMargin = const Duration(seconds: 3),
    SsbChannelSession Function(AudioTrainingProfile profile)?
    channelSessionFactory,
    NoiseBedRenderer? noiseBedRenderer,
    NoiseBedPrewarmer? noiseBedPrewarmer,
    bool? gateFirstSegmentOnBed,
  }) : _engine = engine ?? SoLoudAudioEngine(),
       _estimateDuration = estimateDuration ?? _defaultEstimateDuration,
       _channelSessionFactory = channelSessionFactory ?? SsbChannelSession.new,
       _noiseBedRenderer = noiseBedRenderer ?? createNoiseBedRenderer(),
       _prewarmer = noiseBedPrewarmer,
       _gateFirstSegmentOnBed =
           gateFirstSegmentOnBed ?? PlatformCapabilities.isWeb {
    // Upload the standby floor as soon as the idle prewarmer finishes rendering
    // it, so a run start or a replay only has to call `play()`.
    _prewarmer?.onPrepared = preArmPreparedNoiseBed;
  }

  final AudioEngine _engine;
  final Duration Function(int byteLength) _estimateDuration;
  final Duration _watchdogMargin;
  final SsbChannelSession Function(AudioTrainingProfile profile)
  _channelSessionFactory;
  final NoiseBedRenderer _noiseBedRenderer;
  final NoiseBedPrewarmer? _prewarmer;

  /// Web-only: the single-threaded web backend needs the first received signal
  /// to wait briefly for the bed. Native platforms render off-isolate and keep
  /// their previous behaviour.
  final bool _gateFirstSegmentOnBed;

  final List<_PendingSegment> _pending = <_PendingSegment>[];
  _ActiveSegment? _active;
  Completer<void>? _idleCompleter;

  /// One pre-synthesised segment for the next question, produced while the
  /// previous sign-off is still audible. The key (callsigns + voice dirs +
  /// mode) is validated at playback time so a stale slot is never played.
  _PreparedSegment? _prepared;

  /// Bumped whenever the current segment is superseded, so a late completion
  /// event from an already replaced segment is ignored.
  int _generation = 0;

  /// Latency instrumentation: when the run started, when the previous segment
  /// finished, and whether the first segment was already logged.
  DateTime? _playStartedAt;
  DateTime? _requestStartedAt;
  DateTime? _lastFinishedAt;
  bool _firstSegmentLogged = false;
  int _bedInitMs = 0;
  int _bedRenderMs = 0;
  int _dbHeaderMs = 0;
  int _lastDspMs = 0;
  int _preparedDspMs = 0;
  int _fadeInMs = 0;
  bool _bedOffMainThread = false;

  bool _stopped = true;

  /// Frozen by the training pause. The active segment keeps its playback
  /// position and the queue is left untouched, so resuming continues from the
  /// exact pause point.
  bool _paused = false;

  AudioTrainingProfile? _trainingProfile;
  SsbChannelSession? _channelSession;
  Uint8List? _noiseBedPcm;

  /// Actual volume sent to the looping receiver bed.
  ///
  /// Run/S&P use the calibrated hiss-floor gain from [SsbChannelSession];
  /// pile-up calibrates against the bed's measured RMS so the weakest
  /// competitor keeps its configured SNR margin.
  double _bedVolume = 0;

  /// A bed start that is still wanted but has not succeeded yet, for example
  /// because the engine was not initialized. It is retried on the next audio
  /// pump so a whole session cannot silently lose its floor.
  bool _bedWanted = false;

  /// The [_bedBuildGeneration] whose bed build is currently in flight.
  ///
  /// A plain boolean could not tell a stale render that is still finishing from
  /// the current one, which made a fast stop/start silently skip the bed. The
  /// generation lets a new session start its own build immediately.
  int? _bedStartingGeneration;
  bool _bedRunning = false;

  /// Completes when the in-flight bed build succeeds or gives up, so the first
  /// incoming segment can wait a bounded time for the floor (design §2.2).
  Completer<void>? _bedReady;
  bool _bedSyncDone = false;
  bool _bedGatePending = false;
  int _bedSyncWaitMs = 0;
  bool _bedPrewarmHit = false;
  bool _bedPreArmAttempted = false;
  bool _bedPreArmed = false;
  bool _bedRetryNeeded = false;
  String _bedStage = 'full';

  /// Upper bound for the first-question sync gate. A failed or pathologically
  /// slow render must never delay the answer beyond this.
  static const Duration _bedSyncTimeout = Duration(milliseconds: 300);

  /// Monotonic build identity: an asynchronous render that finishes after a
  /// new profile, a stop or a pause must be discarded instead of playing.
  int _bedBuildGeneration = 0;

  /// Fade-in applied when the bed first becomes audible, instead of a step.
  static const Duration _bedFadeIn = Duration(milliseconds: 150);

  /// Very short ramp used when the bed starts together with the first question:
  /// the operator should hear the full receiver floor from the first sample,
  /// but an abrupt step would still click.
  static const Duration _bedFadeInSync = Duration(milliseconds: 40);

  /// Tracks playback time elapsed on the looping bed so incoming signals share
  /// the exact noise-floor schedule phase, pausing in sync with the bed.
  final Stopwatch _bedClock = Stopwatch();

  /// The receiver floor is constant while signals are received; only the
  /// operator's own transmission mutes it (the receiver is switched off).
  static const Duration _bedDuckAttack = Duration(milliseconds: 30);
  static const Duration _bedDuckRelease = Duration(milliseconds: 350);
  static const double _ownSignalDuck = 0.0;

  bool get isStarted => !_stopped;

  bool get isPaused => _paused;

  /// Installs (or clears) the per-session training profile.
  ///
  /// Only incoming stations are processed; the operator's own audio is queued
  /// untouched. The receiver noise bed lives outside the segment queue and is
  /// started or stopped here so it never disturbs [isPlaying].
  void setTrainingProfile(AudioTrainingProfile? profile) {
    final stopwatch = Stopwatch()..start();
    _prepared = null;
    _trainingProfile = profile;
    _channelSession = profile == null ? null : _channelSessionFactory(profile);
    // The bed itself is rendered asynchronously: constructing the session is
    // now cheap because the noise-shaper calibration is cached, and blocking
    // the RUN tap for ~410 ms just to synthesise a floor no longer applies.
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
    _bedInitMs = stopwatch.elapsedMilliseconds;

    if (!isStarted) {
      _bedWanted = false;
      return;
    }
    if (profile == null) {
      _bedWanted = false;
      unawaited(_engine.stopNoiseBed().catchError((_) {}));
    } else {
      _bedWanted = true;
      _ensureNoiseBed();
    }
  }

  /// Marks the user-visible start of a run so the first-segment latency log
  /// includes the preflight work that happens before [startPlay].
  void setLatencyOrigin(DateTime at) {
    _requestStartedAt = at;
    _dbHeaderMs = 0;
    _lastDspMs = 0;
    _preparedDspMs = 0;
  }

  /// Records how long the run-start header write took, for the first-audio
  /// latency breakdown. The write runs off the audio path.
  void recordDbHeaderMs(int milliseconds) {
    _dbHeaderMs = milliseconds;
  }

  /// Realtime bed gain adjustment from the settings page.
  void setNoiseBedVolume(double volume) {
    _engine.setNoiseBedVolume(volume);
  }

  double _elapsedSecondsSinceBedStart() =>
      _bedClock.elapsedMicroseconds / 1000000.0;

  /// Starts the bed when one is wanted and the engine is ready.
  ///
  /// Renders lazily: the first call kicks the off-thread render, later calls
  /// start the already-rendered buffer (or retry a failed engine start).
  void _ensureNoiseBed() {
    if (_paused ||
        !_bedWanted ||
        _bedStartingGeneration == _bedBuildGeneration ||
        !_engine.isInitialized) {
      return;
    }
    if (_bedRunning) {
      return;
    }
    _preArmNoiseBed();
    unawaited(_startNoiseBed());
  }

  /// Uploads the prewarmed bed without playing it, so the RUN tap only pays for
  /// `play()` (design §2.1.2).
  void _preArmNoiseBed() {
    if (_bedPreArmAttempted) return;
    final profile = _trainingProfile;
    if (profile == null) return;
    final prepared = _prewarmer?.preparedFor(
      profile.difficulty,
      profile.audioSeed,
    );
    if (prepared == null || prepared.pcm.isEmpty) return;
    _bedPreArmAttempted = true;
    _uploadPreparedBed(prepared);
  }

  /// Uploads the standby floor while the app is idle.
  ///
  /// Called by [NoiseBedPrewarmer] as soon as a render completes (and after the
  /// engine becomes usable), so neither a RUN tap nor a replay pays for the
  /// `loadMem` on the UI path. The engine keeps a single hot source, so a later
  /// start with the identical buffer skips the upload entirely.
  void preArmPreparedNoiseBed([PreparedNoiseBed? bed]) {
    final prepared = bed ?? _prewarmer?.prepared;
    if (prepared == null || prepared.pcm.isEmpty) {
      return;
    }
    if (!_engine.isInitialized) {
      return;
    }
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

  Future<void> _startNoiseBed() async {
    final profile = _trainingProfile;
    final session = _channelSession;
    if (profile == null || session == null) {
      _bedWanted = false;
      return;
    }

    final generation = _bedBuildGeneration;
    _bedStartingGeneration = generation;
    final ready = _bedReady ??= Completer<void>();
    try {
      var pcm = _noiseBedPcm;
      var bedVolume = _bedVolume;

      if (pcm == null) {
        final prepared = _prewarmer?.preparedFor(
          profile.difficulty,
          profile.audioSeed,
        );
        if (prepared != null && prepared.pcm.isNotEmpty) {
          pcm = prepared.pcm;
          bedVolume = session.resolvedBedVolumeWith(prepared.rms);
          _bedPrewarmHit = true;
          _bedOffMainThread = prepared.offMainThread;
          _bedRenderMs = 0;
          _storeBed(pcm, bedVolume);
        } else if (!_noiseBedRenderer.rendersOffMainThread) {
          // A full 30 s main-thread render cannot fit the first-question gate:
          // start the short intro now and upgrade in the background.
          await _startProgressiveBed(profile, session, generation);
          return;
        } else {
          final rendered = await _renderBed(session, profile, generation);
          if (rendered == null) {
            return;
          }
          pcm = rendered.pcm;
          bedVolume = session.resolvedBedVolumeWith(rendered.rms);
          _bedOffMainThread = rendered.offMainThread;
          _bedRenderMs = rendered.elapsedMs;
          _storeBed(pcm, bedVolume);
        }
      }

      if (!_bedWanted || _stopped || _trainingProfile != profile) {
        return;
      }

      // Start silent: a received signal may have begun during the render, and
      // an abrupt hiss step is audible. The fade-in below lands on the
      // calibrated level unless our own transmission is active, in which case
      // the bed stays muted until [_releaseBed].
      final uploadWatch = Stopwatch()..start();
      final started = await _engine.startNoiseBed(pcm, volume: 0.0);
      uploadWatch.stop();
      await _onBedStarted(
        started: started,
        profile: profile,
        generation: generation,
        bytes: pcm.lengthInBytes,
        uploadMs: uploadWatch.elapsedMilliseconds,
      );
    } finally {
      // Only clear the flag this build owns: a newer generation may already be
      // building its own bed and must not be unblocked or have its completer
      // completed by a stale attempt.
      if (_bedStartingGeneration == generation) {
        _bedStartingGeneration = null;
      }
      if (!ready.isCompleted) {
        ready.complete();
      }
      if (_bedRetryNeeded &&
          _bedWanted &&
          !_stopped &&
          !_paused &&
          _engine.isInitialized) {
        _bedRetryNeeded = false;
        _ensureNoiseBed();
      }
    }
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
    } catch (error, stackTrace) {
      // Keep the session running without a floor instead of failing all audio;
      // the next pump retries the render.
      log.warn(
        'noise bed render failed',
        tag: 'audio.bed',
        error: error,
        stackTrace: stackTrace,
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
    } catch (error, stackTrace) {
      log.warn(
        'noise bed fast intro failed',
        tag: 'audio.bed',
        error: error,
        stackTrace: stackTrace,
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
    final started = await _engine.startNoiseBed(fast.pcm, volume: 0.0);
    uploadWatch.stop();
    final ok = await _onBedStarted(
      started: started,
      profile: profile,
      generation: generation,
      bytes: fast.pcm.lengthInBytes,
      uploadMs: uploadWatch.elapsedMilliseconds,
    );
    if (!ok) {
      return;
    }
    unawaited(_upgradeToFullBed(profile, session, generation));
  }

  Future<void> _upgradeToFullBed(
    AudioTrainingProfile profile,
    SsbChannelSession session,
    int generation,
  ) async {
    final watch = Stopwatch()..start();
    NoiseBedRenderResult full;
    try {
      full = await _noiseBedRenderer.render(
        session.simConfig,
        session.bedDuration,
        isAudioActive: _hasQueuedAudio,
      );
    } catch (error, stackTrace) {
      log.warn(
        'noise bed full render failed after fast intro',
        tag: 'audio.bed',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    watch.stop();
    if (generation != _bedBuildGeneration ||
        _stopped ||
        _trainingProfile != profile ||
        !_bedRunning) {
      return;
    }

    final volume = session.resolvedBedVolumeWith(full.rms);
    // Never let the upgrade leak the floor while the operator transmits.
    final target = isMePlaying() ? _ownSignalDuck : volume;
    final upgraded = await _engine.upgradeNoiseBed(
      full.pcm,
      volume: target,
      crossfade: _bedFadeIn,
    );
    if (!upgraded) {
      return;
    }
    if (generation != _bedBuildGeneration ||
        _stopped ||
        _trainingProfile != profile) {
      return;
    }
    _storeBed(full.pcm, volume);
    _bedRenderMs = watch.elapsedMilliseconds;
    _bedStage = 'upgraded';
    if (_paused) {
      _engine.setNoiseBedPaused(true);
    }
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
        'bytes': full.pcm.lengthInBytes,
      },
    );
  }

  Future<bool> _onBedStarted({
    required bool started,
    required AudioTrainingProfile profile,
    required int generation,
    required int bytes,
    required int uploadMs,
  }) async {
    if (generation != _bedBuildGeneration ||
        !_bedWanted ||
        _stopped ||
        _trainingProfile != profile) {
      if (started && (_stopped || _trainingProfile == null)) {
        unawaited(_engine.stopNoiseBed().catchError((_) {}));
      }
      if (!_stopped && _bedWanted && _trainingProfile != null) {
        _bedRetryNeeded = true;
      }
      return false;
    }
    // On failure keep `_bedWanted` set and retry on the next pump.
    _bedWanted = !started;
    if (!started) {
      return false;
    }

    _bedRunning = true;
    _bedClock
      ..stop()
      ..reset();
    if (_paused) {
      _engine.setNoiseBedPaused(true);
    } else {
      _bedClock.start();
      if (!isMePlaying()) {
        // Starting inside the first-question gate uses a very short ramp so
        // the full floor is audible from the first millisecond.
        final fade = _bedSyncDone ? _bedFadeIn : _bedFadeInSync;
        _fadeInMs = fade.inMilliseconds;
        _engine.fadeNoiseBedVolume(_bedVolume, fade);
      }
    }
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
    return true;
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
  void _applyBedFor(bool isMyAudio) {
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

  Future<void> startPlay() async {
    _reset();
    _stopped = false;
    _paused = false;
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
    _playStartedAt = DateTime.now();
    _lastFinishedAt = null;
    _firstSegmentLogged = false;
    if (_trainingProfile != null) {
      _bedWanted = true;
      _ensureNoiseBed();
    }
  }

  void stopPlay() {
    _paused = false;
    _reset();
    _stopped = true;
    _prepared = null;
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
    _engine.setNoiseBedPaused(false);
    // The uploaded source stays hot inside the engine so a replay or the next
    // run can start the floor without paying the upload again.
    unawaited(_engine.stopNoiseBed().catchError((_) {}));
  }

  /// Freezes audio in place for the training pause.
  ///
  /// Unlike [stopPlay] this keeps the active voice, the queue and the noise
  /// bed; it only pauses them. The per-segment watchdog is cancelled so the
  /// pause can never be mistaken for a stuck playback.
  void pause() {
    if (_stopped || _paused) {
      return;
    }
    _paused = true;
    _bedClock.stop();

    final active = _active;
    active?.watchdog?.cancel();
    active?.watchdog = null;
    active?.audioSegment.pause();

    _engine.setNoiseBedPaused(true);
  }

  /// Continues from the exact pause point: the same segment resumes and the
  /// queue is untouched — no rewind, no replay, no re-enqueue.
  void resume() {
    if (!_paused) {
      return;
    }
    _paused = false;

    final active = _active;
    if (active != null) {
      if (active.audioSegment.hasVoice) {
        active.audioSegment.resume();
        // Re-arm with the full timeout: the paused span must not count.
        active.watchdog = Timer(
          active.watchdogDuration,
          () => _onSegmentFinished(active.generation),
        );
      } else {
        // The clip ended while paused; advance instead of waiting for a voice
        // that no longer exists.
        _onSegmentFinished(active.generation);
      }
    }

    _engine.setNoiseBedPaused(false);
    if (_bedRunning) {
      _bedClock.start();
    }
    _pump();
  }

  /// Drops everything queued or playing.
  void resetStream() {
    _reset();
  }

  /// Whether a segment is actually playing or queued.
  ///
  /// Unlike [isPlaying] this ignores the bed gate: while the gate waits for the
  /// floor the main thread is idle, so a chunked render must not back off.
  bool _hasQueuedAudio() => _active != null || _pending.isNotEmpty;

  /// Whether a segment is audible, queued or still waiting for the bed gate.
  ///
  /// The gate state must count as playing: `_pump()` removes the segment from
  /// the queue *before* it waits for the bed, so without [_bedGatePending] every
  /// caller would conclude the playback already finished and stop it.
  bool isPlaying() => _active != null || _pending.isNotEmpty || _bedGatePending;

  /// Resolves immediately when nothing is playing or queued, otherwise waits
  /// until the active segment and any queued segments drain (or are reset).
  ///
  /// Driven directly by [_onSegmentFinished] and [_reset] so callers do not
  /// depend on periodic Dart timers to notice playback completion.
  Future<void> waitUntilIdle() {
    if (!isPlaying()) {
      return Future<void>.value();
    }
    return (_idleCompleter ??= Completer<void>()).future;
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

  bool isMePlaying() => _active?.isMyAudio ?? false;

  /// Applies the receive chain once, so live queueing and the pre-synthesised
  /// next question share the exact same processing.
  Uint8List _processForQueue(
    Uint8List pcmData, {
    required bool isMyAudio,
    required bool isLevelNormalized,
    required bool isQsbApplied,
  }) {
    final session = _channelSession;
    if (isMyAudio || session == null) {
      return pcmData;
    }
    return session.processIncoming(
      pcmData,
      sessionSeconds: _elapsedSecondsSinceBedStart(),
      normalize: !isLevelNormalized,
      applySignalPlan: !isQsbApplied,
    );
  }

  /// Pre-synthesises the next question while the current one finishes.
  ///
  /// The result is a single slot: only a playback whose [key] matches is
  /// allowed to consume it, and a profile change, stop, reset or abandon
  /// clears it. Returns false when the player was stopped or the input empty.
  bool prepareNextAudio(
    Uint8List pcmData, {
    required Object key,
    bool isMyAudio = false,
    bool isLevelNormalized = false,
    bool isQsbApplied = false,
  }) {
    if (_stopped || pcmData.isEmpty) {
      return false;
    }
    final stopwatch = Stopwatch()..start();
    final processed = _processForQueue(
      pcmData,
      isMyAudio: isMyAudio,
      isLevelNormalized: isLevelNormalized,
      isQsbApplied: isQsbApplied,
    );
    stopwatch.stop();
    _preparedDspMs = stopwatch.elapsedMilliseconds;
    _prepared = _PreparedSegment(
      key: key,
      pcm: processed,
      isMyAudio: isMyAudio,
    );
    log.debug(
      'next audio prepared',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'key': '$key',
        'dspMs': stopwatch.elapsedMilliseconds,
        'bytes': pcmData.lengthInBytes,
      },
    );
    return true;
  }

  /// Enqueues the pre-synthesised next question when [key] still matches.
  ///
  /// Returns false when there is no valid slot, in which case the caller
  /// composes and queues the audio normally.
  bool addPreparedAudio(Object key) {
    final prepared = _prepared;
    if (prepared == null || prepared.key != key || _stopped) {
      return false;
    }
    _prepared = null;
    _ensureNoiseBed();
    _lastDspMs = _preparedDspMs;

    final stopwatch = Stopwatch()..start();
    _pending.add(_PendingSegment(prepared.pcm, prepared.isMyAudio));
    _pump();
    stopwatch.stop();
    log.debug(
      'prepared next audio used',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'key': '$key',
        'queueMs': stopwatch.elapsedMilliseconds,
        'bytes': prepared.pcm.lengthInBytes,
      },
    );
    return true;
  }

  /// Drops the prepared slot, optionally only when it belongs to [key].
  void clearPreparedAudio([Object? key]) {
    if (key == null || _prepared?.key == key) {
      _prepared = null;
    }
  }

  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    bool isMyAudio = false,
    bool isLevelNormalized = false,
    bool isQsbApplied = false,
    int? loadMs,
  }) {
    if (_stopped || pcmData.isEmpty) {
      return;
    }
    _ensureNoiseBed();

    if (isResetCurrentStream) {
      _reset();
    }

    final stopwatch = Stopwatch()..start();
    final processed = _processForQueue(
      pcmData,
      isMyAudio: isMyAudio,
      isLevelNormalized: isLevelNormalized,
      isQsbApplied: isQsbApplied,
    );
    stopwatch.stop();
    _lastDspMs = stopwatch.elapsedMilliseconds;

    log.debug(
      'audio segment queued',
      tag: 'audio.latency',
      fields: <String, Object?>{
        'loadMs': ?loadMs,
        'dspMs': stopwatch.elapsedMilliseconds,
        'bytes': pcmData.lengthInBytes,
        'isMyAudio': isMyAudio,
      },
    );

    _pending.add(_PendingSegment(processed, isMyAudio));
    _pump();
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
  bool _shouldGateFirstIncoming(_PendingSegment segment) =>
      _gateFirstSegmentOnBed &&
      !segment.isMyAudio &&
      !_bedSyncDone &&
      _bedWanted &&
      !_bedRunning &&
      _engine.isInitialized;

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

  void _startSegment(_PendingSegment segment) {
    if (!_engine.isInitialized) {
      log.warn(
        'audio engine not initialized, dropping segment',
        tag: 'audio.player',
      );
      _notifyIdleIfNeeded();
      return;
    }

    AudioSegment? audioSegment;
    final queueWatch = Stopwatch()..start();
    try {
      audioSegment = _engine.createSegment(segment.pcm);
    } catch (error, stackTrace) {
      log.error(
        'failed to queue audio segment',
        tag: 'audio.player',
        error: error,
        stackTrace: stackTrace,
      );
      _notifyIdleIfNeeded();
      return;
    }
    queueWatch.stop();

    if (audioSegment == null) {
      log.warn(
        'audio engine could not create a segment, dropping it',
        tag: 'audio.player',
      );
      _notifyIdleIfNeeded();
      return;
    }

    _logSegmentTiming(segment, soloudQueueMs: queueWatch.elapsedMilliseconds);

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
    _applyBedFor(segment.isMyAudio);

    // Listen before start() so even a very short clip cannot be missed.
    active.finishedSubscription = audioSegment.finished.listen(
      (_) => _onSegmentFinished(generation),
    );

    // Safety net: never leave the queue stuck if the engine fails to report
    // the voice ending.
    active.watchdog = Timer(
      watchdogDuration,
      () => _onSegmentFinished(generation),
    );

    try {
      audioSegment.start();
    } catch (error, stackTrace) {
      log.error(
        'failed to play audio segment',
        tag: 'audio.player',
        error: error,
        stackTrace: stackTrace,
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

  /// Records how long the first segment took and any audible gap between
  /// consecutive segments, so a slow device shows up in the log before users
  /// report choppy audio.
  void _logSegmentTiming(
    _PendingSegment segment, {
    required int soloudQueueMs,
  }) {
    final now = DateTime.now();

    if (!_firstSegmentLogged) {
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
          'assetFetchMs': stats.fetchMs,
          'decodeMs': stats.decodeMs,
          'cacheHitRate': stats.cacheHitRate,
          'dspMixMs': _lastDspMs,
          'soloudQueueMs': soloudQueueMs,
          'bytes': segment.pcm.lengthInBytes,
        },
      );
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
}

/// The app's audio is 16-bit mono PCM at 24 kHz.
Duration _defaultEstimateDuration(int byteLength) {
  final sampleCount = byteLength ~/ 2;
  return Duration(microseconds: sampleCount * 1000000 ~/ 24000);
}

class _PendingSegment {
  const _PendingSegment(this.pcm, this.isMyAudio);

  final Uint8List pcm;
  final bool isMyAudio;
}

class _PreparedSegment {
  const _PreparedSegment({
    required this.key,
    required this.pcm,
    required this.isMyAudio,
  });

  final Object key;
  final Uint8List pcm;
  final bool isMyAudio;
}

class _ActiveSegment {
  _ActiveSegment({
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
