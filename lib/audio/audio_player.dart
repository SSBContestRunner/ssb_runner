import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer.dart';
import 'package:ssb_runner/training/training_profile.dart';

part 'audio_player_bed.dart';
part 'audio_player_bed_completion.dart';
part 'audio_player_segments.dart';

/// Receiver-floor injection and gating of one [AudioPlayer].
class AudioBedSetup {
  const new({
    this.renderer,
    this.prewarmer,
    this.gateFirstSegmentOnBed = false,
  });

  /// Renderer shared with the prewarmer; defaults to a fresh platform renderer.
  final NoiseBedRenderer? renderer;

  /// Idle prewarmer that keeps one rendered floor ready.
  final NoiseBedPrewarmer? prewarmer;

  /// Whether the first received signal waits briefly for the bed.
  ///
  /// Enabled on web only: the single-threaded web backend needs the floor
  /// before it can mix the first signal, while native platforms render
  /// off-isolate and keep their previous behaviour.
  final bool gateFirstSegmentOnBed;
}

/// Timing and injection knobs of one [AudioPlayer].
class AudioPlayerTuning {
  const new({
    this.watchdogMargin = const Duration(seconds: 3),
    this.estimateDuration,
    this.channelSessionFactory,
  });

  /// Extra time granted on top of the estimated clip duration.
  final Duration watchdogMargin;

  /// Clip duration estimator; defaults to the 24 kHz PCM length.
  final Duration Function(int byteLength)? estimateDuration;

  /// Channel-session factory; defaults to [SsbChannelSession.new].
  final SsbChannelSession Function(AudioTrainingProfile profile)?
  channelSessionFactory;
}

/// How one clip must be processed and attributed before it is queued.
class AudioClipOptions {
  const new({
    this.isMyAudio = false,
    this.isLevelNormalized = false,
    this.isQsbApplied = false,
  });

  /// Whether the clip is the operator's own transmission.
  final bool isMyAudio;

  /// Whether the clip is already level-normalised.
  final bool isLevelNormalized;

  /// Whether the clip already carries its own QSB envelope and offset.
  final bool isQsbApplied;
}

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
  new({
    AudioEngine? engine,
    AudioPlayerTuning tuning = const AudioPlayerTuning(),
    AudioBedSetup bed = const AudioBedSetup(),
  }) : _engine = engine ?? SoLoudAudioEngine(),
       _estimateDuration = tuning.estimateDuration ?? _defaultEstimateDuration,
       _watchdogMargin = tuning.watchdogMargin,
       _channelSessionFactory =
           tuning.channelSessionFactory ?? SsbChannelSession.new,
       _noiseBedRenderer = bed.renderer ?? createNoiseBedRenderer(),
       _prewarmer = bed.prewarmer,
       _gateFirstSegmentOnBed = bed.gateFirstSegmentOnBed {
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

  /// Monotonic build identity: an asynchronous render that finishes after a
  /// new profile, a stop or a pause must be discarded instead of playing.
  int _bedBuildGeneration = 0;

  /// Tracks playback time elapsed on the looping bed so incoming signals share
  /// the exact noise-floor schedule phase, pausing in sync with the bed.
  final Stopwatch _bedClock = Stopwatch();

  bool get isStarted => !_stopped;

  bool get isPaused => _paused;

  /// Current playback position when the backend reports it; null otherwise.
  Duration? get playbackPosition {
    final segment = _active?.audioSegment;
    if (segment case final AudioSegmentPosition positioned) {
      return positioned.playbackPosition;
    }
    return null;
  }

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
    _resetBedState();
    _bedInitMs = stopwatch.elapsedMilliseconds;

    if (!isStarted) {
      _bedWanted = false;
      return;
    }
    if (profile == null) {
      _bedWanted = false;
      unawaited(_engine.stopNoiseBed().catchError((_) {}));
    } else if (profile.hasEnvironmentBed) {
      _bedWanted = true;
      _ensureNoiseBed();
    } else {
      // Every environment source is off: no bed to render, upload or wait for.
      _bedWanted = false;
      unawaited(_engine.stopNoiseBed().catchError((_) {}));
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
    if (_dbHeaderMs != milliseconds) {
      _dbHeaderMs = milliseconds;
    }
  }

  /// Realtime bed gain adjustment from the settings page.
  void setNoiseBedVolume(double volume) {
    _engine.setNoiseBedVolume(volume);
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

  Future<void> startPlay() async {
    _reset();
    _stopped = false;
    _paused = false;
    _resetBedForStart();
    _playStartedAt = DateTime.now();
    _lastFinishedAt = null;
    _firstSegmentLogged = false;
    if (_trainingProfile?.hasEnvironmentBed ?? false) {
      _bedWanted = true;
      _ensureNoiseBed();
    }
  }

  void stopPlay() {
    _paused = false;
    _reset();
    _stopped = true;
    _prepared = null;
    _resetBedForStop();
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

    _engine.setNoiseBedPaused(paused: true);
  }

  /// Continues from the exact pause point: the same segment resumes and the
  /// queue is untouched — no rewind, no replay, no re-enqueue.
  void resume() {
    if (!_paused) {
      return;
    }
    _paused = false;
    _resumeActive();
    _engine.setNoiseBedPaused(paused: false);
    if (_bedRunning) {
      _bedClock.start();
    }
    _pump();
  }

  /// Drops everything queued or playing.
  void resetStream() {
    _reset();
  }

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

  bool isMePlaying() => _active?.isMyAudio ?? false;

  /// Pre-synthesises the next question while the current one finishes.
  ///
  /// The result is a single slot: only a playback whose [key] matches is
  /// allowed to consume it, and a profile change, stop, reset or abandon
  /// clears it. Returns false when the player was stopped or the input empty.
  bool prepareNextAudio(
    Uint8List pcmData, {
    required Object key,
    AudioClipOptions clip = const AudioClipOptions(),
  }) {
    if (_stopped || pcmData.isEmpty) {
      return false;
    }
    final stopwatch = Stopwatch()..start();
    final processed = _processForQueue(pcmData, clip);
    stopwatch.stop();
    _preparedDspMs = stopwatch.elapsedMilliseconds;
    _prepared = _PreparedSegment(
      key: key,
      pcm: processed,
      isMyAudio: clip.isMyAudio,
    );
    _logPreparedAudio(
      key: key,
      bytes: pcmData.lengthInBytes,
      dspMs: stopwatch.elapsedMilliseconds,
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
    _logPreparedUsed(
      key: key,
      bytes: prepared.pcm.lengthInBytes,
      queueMs: stopwatch.elapsedMilliseconds,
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
    AudioClipOptions clip = const AudioClipOptions(),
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
    final processed = _processForQueue(pcmData, clip);
    stopwatch.stop();
    _lastDspMs = stopwatch.elapsedMilliseconds;

    _logQueuedSegment(
      bytes: pcmData.lengthInBytes,
      dspMs: stopwatch.elapsedMilliseconds,
      clip: clip,
      loadMs: loadMs,
    );

    _pending.add(_PendingSegment(processed, clip.isMyAudio));
    _pump();
  }
}
