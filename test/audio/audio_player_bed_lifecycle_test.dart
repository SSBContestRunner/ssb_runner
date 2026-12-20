import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

final ResolvedDifficulty _standardResolved = TrainingDifficulty.standard
    .resolve(TrainingMode.run);
final ResolvedDifficulty _advancedResolved = TrainingDifficulty.advanced
    .resolve(TrainingMode.run);

final _profile = AudioTrainingProfile.resolved(
  resolved: _standardResolved,
  seeds: const TrainingSeeds(questionSeed: 1, audioSeed: 5),
  volume: 1,
);

final _otherProfile = AudioTrainingProfile.resolved(
  resolved: _advancedResolved,
  seeds: const TrainingSeeds(questionSeed: 2, audioSeed: 6),
  volume: 1,
);

const double _fastRms = 0.08;
const double _fullRms = 0.11;

Uint8List _pcm(int bytes) => Uint8List(bytes)..fillRange(0, bytes, 1);

/// Renderer whose behaviour is chosen per call, with optional manual completion.
class _FakeRenderer implements NoiseBedRenderer {
  new({this.offMainThread = true, this.manual = false, this.failOnCall});

  final bool offMainThread;
  final bool manual;

  /// 1-based index of the render that fails, or null for none.
  final int? failOnCall;

  final List<Duration> durations = <Duration>[];
  final List<Completer<NoiseBedRenderResult>> pending =
      <Completer<NoiseBedRenderResult>>[];
  bool Function()? audioActiveProbe;

  @override
  bool get rendersOffMainThread => offMainThread;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) {
    durations.add(duration);
    audioActiveProbe = isAudioActive;
    if (failOnCall == durations.length) {
      return Future<NoiseBedRenderResult>.error(StateError('render failed'));
    }
    final result = NoiseBedRenderResult(
      pcm: _pcm(duration == fastBedDuration ? 240 : 480),
      rms: duration == fastBedDuration ? _fastRms : _fullRms,
      offMainThread: offMainThread,
    );
    if (!manual) {
      return Future<NoiseBedRenderResult>.syncValue(result);
    }
    final completer = Completer<NoiseBedRenderResult>();
    pending.add(completer);
    return completer.future;
  }

  void completeAt(int index) {
    pending[index].complete(
      NoiseBedRenderResult(
        pcm: _pcm(480 + index),
        rms: _fullRms,
        offMainThread: offMainThread,
      ),
    );
  }
}

class _FakeEngine implements AudioEngine {
  bool createThrows = false;
  bool segmentStartThrows = false;
  bool segmentHasVoice = true;
  bool startBedResult = true;
  bool upgradeBedResult = false;

  /// When true, every `startNoiseBed` waits for the test to release it.
  bool gated = false;

  final List<Completer<bool>> gates = <Completer<bool>>[];

  final List<Uint8List> preloaded = <Uint8List>[];
  final List<Uint8List> startedBeds = <Uint8List>[];
  final List<Uint8List> upgradedBeds = <Uint8List>[];
  final List<double> upgradeVolumes = <double>[];
  final List<bool> pausedValues = <bool>[];
  final List<_FakeSegment> segments = <_FakeSegment>[];
  int startCalls = 0;
  int stopCalls = 0;
  int upgradeCalls = 0;

  @override
  bool isInitialized = true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    if (createThrows) {
      throw StateError('no segment');
    }
    final segment = _FakeSegment(
      hasVoice: segmentHasVoice,
      throwOnStart: segmentStartThrows,
    );
    segments.add(segment);
    return segment;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async {
    preloaded.add(pcm);
    return true;
  }

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) {
    startCalls++;
    startedBeds.add(pcm);
    if (gated) {
      final gate = Completer<bool>();
      gates.add(gate);
      return gate.future;
    }
    return Future<bool>.syncValue(startBedResult);
  }

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async {
    upgradeCalls++;
    upgradedBeds.add(pcm);
    upgradeVolumes.add(volume);
    return upgradeBedResult;
  }

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) => pausedValues.add(paused);

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {
    stopCalls++;
  }
}

class _FakeSegment implements AudioSegment {
  new({required this.hasVoice, this.throwOnStart = false});

  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  bool hasVoice;

  final bool throwOnStart;
  bool started = false;

  @override
  Stream<void> get finished => _finished.stream;

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }

  @override
  void start() {
    started = true;
    if (throwOnStart) {
      throw StateError('voice allocation failed');
    }
  }

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// Waits until the asynchronous bed pipeline reached an observable state.
Future<void> _waitFor(bool Function() condition, String reason) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(reason);
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late AppLogger loggerRecorder;

  setUp(() {
    loggerRecorder = AppLogger.memoryBacked();
    installLogger(loggerRecorder);
  });

  tearDown(() => installLogger(AppLogger.consoleOnly()));

  bool logged(String needle) =>
      loggerRecorder.diagnosticLines.any((line) => line.contains(needle));

  group('prewarmed floor', () {
    test(
      'a prepared bed is uploaded and then started without a render',
      () async {
        final renderer = _FakeRenderer();
        final prewarmer = NoiseBedPrewarmer(renderer: renderer);
        await prewarmer.prepare(difficulty: _standardResolved, audioSeed: 5);
        final prepared = prewarmer.prepared!;
        final engine = _FakeEngine();
        final player = AudioPlayer(
          engine: engine,
          bed: AudioBedSetup(
            renderer: _FakeRenderer(offMainThread: false),
            prewarmer: prewarmer,
          ),
        )..setTrainingProfile(_profile);

        await player.startPlay();
        await _waitFor(
          () => engine.startCalls == 1,
          'the prewarmed bed never started',
        );

        expect(engine.preloaded.single, same(prepared.pcm));
        expect(engine.startedBeds.single, same(prepared.pcm));
        player.stopPlay();
      },
    );

    test(
      'preArmPreparedNoiseBed does nothing without a prepared bed',
      () async {
        final prewarmer = NoiseBedPrewarmer(renderer: _FakeRenderer());
        final engine = _FakeEngine();
        AudioPlayer(
          engine: engine,
          bed: AudioBedSetup(prewarmer: prewarmer),
        ).preArmPreparedNoiseBed();

        await pumpEventQueue();

        expect(engine.preloaded, isEmpty);
      },
    );

    test('the stand-by floor is uploaded as soon as the render lands', () async {
      final prewarmer = NoiseBedPrewarmer(renderer: _FakeRenderer());
      final engine = _FakeEngine()..isInitialized = false;
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(prewarmer: prewarmer),
      );

      // An engine that is not ready yet must not be handed the buffer.
      await prewarmer.prepare(difficulty: _standardResolved, audioSeed: 5);
      final prepared = prewarmer.prepared!;
      await pumpEventQueue();
      expect(engine.preloaded, isEmpty);

      // Once the engine reports ready the idle window uploads the same buffer.
      engine.isInitialized = true;
      player.preArmPreparedNoiseBed();
      await pumpEventQueue();
      expect(engine.preloaded.single, same(prepared.pcm));
    });

    test('setNoiseBedVolume is forwarded to the engine', () {
      final engine = _FakeEngine();
      final player = AudioPlayer(engine: engine)..setNoiseBedVolume(0.25);

      expect(player.isStarted, isFalse);
      player.stopPlay();
    });
  });

  group('bed render failures', () {
    test('a failed render keeps the session alive without a floor', () async {
      final renderer = _FakeRenderer(failOnCall: 1);
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer),
      )..setTrainingProfile(_profile);

      await player.startPlay();
      await _waitFor(() => renderer.durations.isNotEmpty, 'no render started');
      await pumpEventQueue();

      expect(engine.startCalls, 0);
      expect(logged('noise bed render failed'), isTrue);

      // The failed session does not keep retrying on every pump.
      player.addAudioData(Uint8List(8));
      await pumpEventQueue();
      expect(renderer.durations, hasLength(1));
      player.stopPlay();
    });

    test(
      'a failed fast intro leaves the floor off but keeps playing',
      () async {
        final renderer = _FakeRenderer(offMainThread: false, failOnCall: 1);
        final engine = _FakeEngine();
        final player = AudioPlayer(
          engine: engine,
          bed: AudioBedSetup(renderer: renderer),
        )..setTrainingProfile(_profile);

        await player.startPlay();
        await _waitFor(() => renderer.durations.isNotEmpty, 'no fast render');

        expect(renderer.durations.single, fastBedDuration);
        expect(engine.startCalls, 0);
        expect(logged('noise bed fast intro failed'), isTrue);

        player
          ..addAudioData(Uint8List(8))
          ..stopPlay();
        await pumpEventQueue();
        expect(engine.segments, hasLength(1));
      },
    );

    test('a failed upgrade keeps the fast intro audible', () async {
      final renderer = _FakeRenderer(offMainThread: false, failOnCall: 2);
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer),
      )..setTrainingProfile(_profile);

      await player.startPlay();
      await _waitFor(() => renderer.durations.length == 2, 'no upgrade render');
      await pumpEventQueue();

      expect(engine.startCalls, 1);
      expect(engine.upgradeCalls, 0);
      expect(logged('noise bed full render failed after fast intro'), isTrue);
      player.stopPlay();
    });
  });

  group('progressive two-stage bed', () {
    test('the fast intro is upgraded to the full bed', () async {
      final renderer = _FakeRenderer(offMainThread: false, manual: true);
      final engine = _FakeEngine()..upgradeBedResult = true;
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer),
      )..setTrainingProfile(_profile);

      await player.startPlay();
      await _waitFor(() => renderer.pending.length == 1, 'no fast render');
      renderer.pending[0].complete(
        NoiseBedRenderResult(
          pcm: _pcm(240),
          rms: _fastRms,
          offMainThread: false,
        ),
      );
      await _waitFor(() => engine.startCalls == 1, 'fast intro never started');
      await _waitFor(() => renderer.pending.length == 2, 'no full render');

      // Pausing while the full bed renders must mute the upgraded bed.
      player.pause();
      renderer.pending[1].complete(
        NoiseBedRenderResult(
          pcm: _pcm(480),
          rms: _fullRms,
          offMainThread: false,
        ),
      );
      await _waitFor(
        () => engine.upgradeCalls == 1,
        'the bed was not upgraded',
      );

      expect(renderer.durations, <Duration>[
        fastBedDuration,
        SsbChannelSession.defaultBedDuration,
      ]);
      expect(
        engine.upgradeVolumes.single,
        closeTo(
          SsbChannelSession(_profile).resolvedBedVolumeWith(_fullRms),
          1e-9,
        ),
      );
      expect(engine.upgradedBeds.single.length, 480);
      expect(engine.pausedValues.last, isTrue);
      expect(logged('noise bed ready'), isTrue);
      player.stopPlay();
    });

    test(
      'a profile change during the fast render retries the new profile',
      () async {
        final renderer = _FakeRenderer(offMainThread: false, manual: true);
        final engine = _FakeEngine();
        final player = AudioPlayer(
          engine: engine,
          bed: AudioBedSetup(renderer: renderer),
        )..setTrainingProfile(_profile);

        await player.startPlay();
        await _waitFor(() => renderer.pending.length == 1, 'no first render');

        player.setTrainingProfile(_otherProfile);
        await _waitFor(() => renderer.pending.length == 2, 'no second render');

        // The first profile's render is stale; it must not start a bed.
        renderer.pending[0].complete(
          NoiseBedRenderResult(
            pcm: _pcm(240),
            rms: _fastRms,
            offMainThread: false,
          ),
        );
        await pumpEventQueue();
        expect(engine.startCalls, 0);

        renderer.pending[1].complete(
          NoiseBedRenderResult(
            pcm: _pcm(300),
            rms: _fastRms,
            offMainThread: false,
          ),
        );
        await _waitFor(
          () => engine.startCalls == 1,
          'the new bed never started',
        );
        expect(engine.startedBeds.single.length, 300);
        player.stopPlay();
      },
    );
  });

  group('bed start races', () {
    test('a bed that starts after the run stopped is stopped again', () async {
      final renderer = _FakeRenderer();
      final engine = _FakeEngine()..gated = true;
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer),
      )..setTrainingProfile(_profile);

      await player.startPlay();
      await _waitFor(() => engine.startCalls == 1, 'the bed never started');

      player.stopPlay();
      expect(engine.stopCalls, 1);

      engine.gates.single.complete(true);
      await pumpEventQueue();

      expect(engine.stopCalls, 2, reason: 'the late voice must be released');
      expect(player.isPlaying(), isFalse);
    });

    test('a bed that starts for a replaced profile is retried', () async {
      final renderer = _FakeRenderer();
      final engine = _FakeEngine()..gated = true;
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer),
      )..setTrainingProfile(_profile);

      await player.startPlay();
      await _waitFor(
        () => engine.startCalls == 1,
        'the first bed never started',
      );

      player.setTrainingProfile(_otherProfile);
      await _waitFor(() => engine.startCalls == 2, 'the new bed never started');

      // The stale start finishes first: it must not claim a running floor.
      engine.gates[0].complete(true);
      await pumpEventQueue();
      expect(logged('noise bed ready'), isFalse);

      engine.gates[1].complete(true);
      await pumpEventQueue();
      expect(logged('noise bed ready'), isTrue);
      player.stopPlay();
    });
  });

  group('segment queue', () {
    test('the pause resume re-arms the watchdog of the paused clip', () async {
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        tuning: AudioPlayerTuning(
          estimateDuration: (_) => const Duration(milliseconds: 15),
          watchdogMargin: Duration.zero,
        ),
      );
      unawaited(player.startPlay());
      player
        ..addAudioData(Uint8List(8))
        ..pause()
        ..resume();

      await player.waitUntilIdle().timeout(const Duration(seconds: 2));
      expect(player.isPlaying(), isFalse);
      player.stopPlay();
    });

    test('resume advances when the clip lost its voice while paused', () async {
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        tuning: AudioPlayerTuning(
          estimateDuration: (_) => const Duration(seconds: 5),
        ),
      );
      unawaited(player.startPlay());
      player
        ..addAudioData(Uint8List(8)) // A
        ..addAudioData(Uint8List(8)); // B, queued

      engine.segments[0].hasVoice = false;
      player
        ..pause()
        ..resume();
      await pumpEventQueue();

      expect(engine.segments, hasLength(2));
      expect(engine.segments[1].started, isTrue);
      player.stopPlay();
    });

    test('a render sees whether audio is queued', () async {
      final renderer = _FakeRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer),
      )..setTrainingProfile(_profile);

      await player.startPlay();
      await _waitFor(() => renderer.audioActiveProbe != null, 'no render');
      expect(renderer.audioActiveProbe!(), isFalse);

      player.addAudioData(Uint8List(8));
      expect(renderer.audioActiveProbe!(), isTrue);
      player.resetStream();
      expect(renderer.audioActiveProbe!(), isFalse);
      player.stopPlay();
    });

    test('a segment that cannot be created is logged and skipped', () async {
      final engine = _FakeEngine()..createThrows = true;
      final player = AudioPlayer(engine: engine);
      unawaited(player.startPlay());

      player.addAudioData(Uint8List(8));

      await player.waitUntilIdle().timeout(const Duration(seconds: 2));
      expect(logged('failed to queue audio segment'), isTrue);
      expect(engine.segments, isEmpty);
      player.stopPlay();
    });

    test('a segment that cannot start is advanced past', () async {
      final engine = _FakeEngine()..segmentStartThrows = true;
      final player = AudioPlayer(engine: engine);
      unawaited(player.startPlay());

      player
        ..addAudioData(Uint8List(8)) // A fails to start
        ..addAudioData(Uint8List(8)); // B must still play
      await pumpEventQueue();

      expect(logged('failed to play audio segment'), isTrue);
      expect(engine.segments, hasLength(2));
      expect(engine.segments[1].started, isTrue);
      player.stopPlay();
    });

    test('a long gap between segments is reported', () async {
      final engine = _FakeEngine();
      final player = AudioPlayer(engine: engine);
      unawaited(player.startPlay());
      player.addAudioData(Uint8List(8));
      engine.segments[0].finish();
      await pumpEventQueue();

      await Future<void>.delayed(const Duration(milliseconds: 60));
      player.addAudioData(Uint8List(8));

      expect(logged('audio segment gap'), isTrue);
      expect(engine.segments, hasLength(2));
      player.stopPlay();
    });
  });
}
