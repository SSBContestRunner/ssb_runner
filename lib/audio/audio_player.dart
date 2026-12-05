import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/logging/app_logger.dart';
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
  }) : _engine = engine ?? SoLoudAudioEngine(),
       _estimateDuration = estimateDuration ?? _defaultEstimateDuration,
       _channelSessionFactory = channelSessionFactory ?? SsbChannelSession.new;

  final AudioEngine _engine;
  final Duration Function(int byteLength) _estimateDuration;
  final Duration _watchdogMargin;
  final SsbChannelSession Function(AudioTrainingProfile profile)
  _channelSessionFactory;

  final List<_PendingSegment> _pending = <_PendingSegment>[];
  _ActiveSegment? _active;
  Completer<void>? _idleCompleter;

  /// Bumped whenever the current segment is superseded, so a late completion
  /// event from an already replaced segment is ignored.
  int _generation = 0;

  /// Latency instrumentation: when the run started, when the previous segment
  /// finished, and whether the first segment was already logged.
  DateTime? _playStartedAt;
  DateTime? _lastFinishedAt;
  bool _firstSegmentLogged = false;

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
  bool _bedStarting = false;
  bool _bedRunning = false;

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
    _trainingProfile = profile;
    _channelSession = profile == null ? null : _channelSessionFactory(profile);
    _noiseBedPcm = _channelSession?.bedPcm();
    _bedVolume = _channelSession?.resolvedBedVolume() ?? 0;
    _bedRunning = false;
    _bedClock
      ..stop()
      ..reset();

    if (!isStarted) {
      _bedWanted = false;
      return;
    }
    if (profile == null) {
      _bedWanted = false;
      _engine.stopNoiseBed().catchError((_) {});
    } else {
      _bedWanted = true;
      _ensureNoiseBed();
    }
  }

  /// Realtime bed gain adjustment from the settings page.
  void setNoiseBedVolume(double volume) {
    _engine.setNoiseBedVolume(volume);
  }

  double _elapsedSecondsSinceBedStart() =>
      _bedClock.elapsedMicroseconds / 1000000.0;

  /// Starts the bed when one is wanted and the engine is ready.
  void _ensureNoiseBed() {
    if (_paused || !_bedWanted || _bedStarting || !_engine.isInitialized) {
      return;
    }
    unawaited(_startNoiseBed());
  }

  Future<void> _startNoiseBed() async {
    final pcm = _noiseBedPcm;
    final profile = _trainingProfile;
    if (pcm == null || profile == null) {
      _bedWanted = false;
      return;
    }

    _bedStarting = true;
    final started = await _engine.startNoiseBed(pcm, volume: _bedVolume);
    _bedStarting = false;

    if (!_bedWanted || _stopped || _trainingProfile != profile) {
      if (started && (_stopped || _trainingProfile == null)) {
        _engine.stopNoiseBed().catchError((_) {});
      }
      return;
    }
    // On failure keep `_bedWanted` set and retry on the next pump.
    _bedWanted = !started;
    if (started) {
      _bedRunning = true;
      _bedClock
        ..stop()
        ..reset();
      if (_paused) {
        _engine.setNoiseBedPaused(true);
      } else {
        _bedClock.start();
      }
    }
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
    _bedWanted = false;
    _bedRunning = false;
    _bedClock
      ..stop()
      ..reset();
    _engine.setNoiseBedPaused(false);
    _engine.stopNoiseBed().catchError((_) {});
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

  bool isPlaying() => _active != null || _pending.isNotEmpty;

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

  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    bool isMyAudio = false,
    bool isLevelNormalized = false,
    bool isQsbApplied = false,
  }) {
    if (_stopped || pcmData.isEmpty) {
      return;
    }
    _ensureNoiseBed();

    if (isResetCurrentStream) {
      _reset();
    }

    final session = _channelSession;
    final processed = !isMyAudio && session != null
        ? session.processIncoming(
            pcmData,
            sessionSeconds: _elapsedSecondsSinceBedStart(),
            normalize: !isLevelNormalized,
            applySignalPlan: !isQsbApplied,
          )
        : pcmData;

    _pending.add(_PendingSegment(processed, isMyAudio));
    _pump();
  }

  void _reset() {
    _generation++;
    _pending.clear();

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
    if (_stopped || _active != null || _pending.isEmpty) {
      return;
    }

    _startSegment(_pending.removeAt(0));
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

    if (audioSegment == null) {
      log.warn(
        'audio engine could not create a segment, dropping it',
        tag: 'audio.player',
      );
      _notifyIdleIfNeeded();
      return;
    }

    _logSegmentTiming(segment);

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
  void _logSegmentTiming(_PendingSegment segment) {
    final now = DateTime.now();

    if (!_firstSegmentLogged) {
      _firstSegmentLogged = true;
      final started = _playStartedAt;
      log.info(
        'first audio segment ready',
        tag: 'audio.latency',
        fields: <String, Object?>{
          if (started != null)
            'sinceStartMs': now.difference(started).inMilliseconds,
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

    finishedSubscription?.cancel();
    finishedSubscription = null;

    if (stopVoice) {
      audioSegment.stop().catchError((_) {});
    }

    audioSegment.dispose().catchError((_) {});
  }
}
