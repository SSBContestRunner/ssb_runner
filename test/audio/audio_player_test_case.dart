import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_player.dart';

Uint8List _pcm([int length = 8]) => Uint8List(length);

void main() {
  late FakeAudioEngine engine;
  late AudioPlayer player;

  setUp(() {
    engine = FakeAudioEngine();
    player = AudioPlayer(engine: engine);
  });

  tearDown(() {
    player.stopPlay();
  });

  test('does nothing until startPlay is called', () {
    player.addAudioData(_pcm());
    expect(engine.segments, isEmpty);
    expect(player.isPlaying(), isFalse);
  });

  test('plays the first segment immediately after startPlay', () {
    unawaited(player.startPlay());
    player.addAudioData(_pcm());

    expect(engine.segments, hasLength(1));
    expect(engine.segments.single.started, isTrue);
    expect(player.isPlaying(), isTrue);
  });

  test('queues later segments until the active one finishes', () async {
    unawaited(player.startPlay());
    player
      ..addAudioData(_pcm())
      ..addAudioData(_pcm());

    expect(engine.segments, hasLength(1));
    expect(player.isPlaying(), isTrue);

    engine.segments.single.finish();
    await pumpEventQueue();

    expect(engine.segments, hasLength(2));
    expect(engine.segments[1].started, isTrue);
    expect(player.isPlaying(), isTrue);
  });

  test('isPlaying becomes false once the queue drains', () async {
    unawaited(player.startPlay());
    player.addAudioData(_pcm());

    engine.segments.single.finish();
    await pumpEventQueue();

    expect(player.isPlaying(), isFalse);
  });

  test('reset interrupts the active segment and drops the queue', () async {
    unawaited(player.startPlay());
    player
      ..addAudioData(_pcm()) // A
      ..addAudioData(_pcm()) // B, queued behind A
      ..addAudioData(_pcm(), isResetCurrentStream: true); // C, interrupts

    expect(engine.segments, hasLength(2)); // A and C only
    expect(engine.segments[0].stopped, isTrue);
    expect(engine.segments[0].disposed, isTrue);
    expect(engine.segments[1].started, isTrue);

    // A's late completion must not advance the queue.
    engine.segments[0].finish();
    await pumpEventQueue();
    expect(engine.segments, hasLength(2));
    expect(engine.segments[1].disposed, isFalse);
  });

  test('isMePlaying reflects the active segment', () async {
    unawaited(player.startPlay());
    player.addAudioData(_pcm());
    expect(player.isMePlaying(), isFalse);

    player.addAudioData(_pcm(), clip: const AudioClipOptions(isMyAudio: true));
    engine.segments[0].finish();
    await pumpEventQueue();

    expect(player.isMePlaying(), isTrue);
  });

  test('resetStream stops everything', () {
    unawaited(player.startPlay());
    player
      ..addAudioData(_pcm())
      ..resetStream();

    expect(player.isPlaying(), isFalse);
    expect(engine.segments.single.stopped, isTrue);
    expect(engine.segments.single.disposed, isTrue);
  });

  test('stopPlay drops queued work and ignores later adds', () {
    unawaited(player.startPlay());
    player
      ..addAudioData(_pcm())
      ..stopPlay()
      ..addAudioData(_pcm());

    expect(engine.segments, hasLength(1));
    expect(player.isPlaying(), isFalse);
  });

  test('skips a segment when the engine allocates no voice', () async {
    engine.hasVoice = (index) => index != 0; // only the first allocation fails
    unawaited(player.startPlay());
    player
      ..addAudioData(_pcm()) // A, no voice
      ..addAudioData(_pcm()); // B, has a voice

    await pumpEventQueue();

    expect(engine.segments, hasLength(2));
    expect(engine.segments[0].started, isTrue);
    expect(engine.segments[1].started, isTrue);
    expect(player.isPlaying(), isTrue);
  });

  test('watchdog advances when a completion event never arrives', () async {
    player = AudioPlayer(
      engine: engine,
      tuning: AudioPlayerTuning(
        estimateDuration: (_) => Duration.zero,
        watchdogMargin: Duration.zero,
      ),
    );
    unawaited(player.startPlay());
    player
      ..addAudioData(_pcm()) // A never reports completion
      ..addAudioData(_pcm()); // B

    expect(engine.segments, hasLength(1));

    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(engine.segments, hasLength(2));
    expect(engine.segments[1].started, isTrue);
  });

  group('waitUntilIdle', () {
    test('resolves immediately when nothing is playing', () async {
      var completed = false;
      await player.waitUntilIdle().then((_) => completed = true);
      expect(completed, isTrue);
    });

    test('resolves as soon as the active segment finishes', () async {
      unawaited(player.startPlay());
      player.addAudioData(_pcm());

      var completed = false;
      final future = player.waitUntilIdle().then((_) => completed = true);
      await pumpEventQueue();
      expect(completed, isFalse);

      engine.segments.single.finish();
      await future;
      expect(completed, isTrue);
    });

    test('waits for queued segments to drain before resolving', () async {
      unawaited(player.startPlay());
      player
        ..addAudioData(_pcm()) // A
        ..addAudioData(_pcm()); // B

      var completed = false;
      final future = player.waitUntilIdle().then((_) => completed = true);

      engine.segments[0].finish();
      await pumpEventQueue();
      expect(completed, isFalse);

      engine.segments[1].finish();
      await future;
      expect(completed, isTrue);
    });

    test(
      'stays pending across pause and resolves after resume finishes',
      () async {
        unawaited(player.startPlay());
        player.addAudioData(_pcm());

        var completed = false;
        final future = player.waitUntilIdle().then((_) => completed = true);

        player.pause();
        await pumpEventQueue();
        expect(completed, isFalse);

        player.resume();
        await pumpEventQueue();
        expect(completed, isFalse);

        engine.segments.single.finish();
        await future;
        expect(completed, isTrue);
      },
    );

    test('resolves on resetStream and stopPlay', () async {
      unawaited(player.startPlay());
      player.addAudioData(_pcm());

      var resetDone = false;
      final resetFuture = player.waitUntilIdle().then((_) => resetDone = true);
      player.resetStream();
      await resetFuture;
      expect(resetDone, isTrue);

      player.addAudioData(_pcm());
      var stopDone = false;
      final stopFuture = player.waitUntilIdle().then((_) => stopDone = true);
      player.stopPlay();
      await stopFuture;
      expect(stopDone, isTrue);
    });

    test(
      'waiting after an interrupting addAudioData tracks the new segment',
      () async {
        unawaited(player.startPlay());
        player.addAudioData(_pcm()); // old segment
        final oldWaiter = player.waitUntilIdle();

        player.addAudioData(_pcm(), isResetCurrentStream: true); // new segment
        await oldWaiter;

        var newDone = false;
        final newWaiter = player.waitUntilIdle().then((_) => newDone = true);
        await pumpEventQueue();
        expect(newDone, isFalse);

        engine.segments[1].finish();
        await newWaiter;
        expect(newDone, isTrue);
      },
    );

    test('resolves when an uninitialized engine drops a segment', () async {
      engine.isInitialized = false;
      unawaited(player.startPlay());
      player.addAudioData(_pcm());

      await expectLater(player.waitUntilIdle(), completes);
    });
  });

  test('playbackPosition reads the active engine segment position', () async {
    expect(player.playbackPosition, isNull);
    unawaited(player.startPlay());
    player.addAudioData(_pcm());
    engine.segments.single.playbackPosition = const Duration(seconds: 2);

    expect(player.playbackPosition, const Duration(seconds: 2));
  });
}

class FakeAudioEngine implements AudioEngine {
  final List<FakeAudioSegment> segments = <FakeAudioSegment>[];
  final List<Uint8List> createdPcm = <Uint8List>[];

  @override
  bool isInitialized = true;

  /// Whether the segment at `index` should get a voice.
  bool Function(int index) hasVoice = (_) => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final index = segments.length;
    final segment = FakeAudioSegment(hasVoice: hasVoice(index));
    segments.add(segment);
    createdPcm.add(pcm);
    return segment;
  }

  Uint8List? noiseBedPcm;
  double noiseBedVolume = 0;
  int startNoiseBedCalls = 0;
  int stopNoiseBedCalls = 0;

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async {
    startNoiseBedCalls++;
    noiseBedPcm = pcm;
    noiseBedVolume = volume;
    return true;
  }

  @override
  void setNoiseBedVolume(double volume) {
    noiseBedVolume = volume;
  }

  bool noiseBedPaused = false;

  @override
  void setNoiseBedPaused({required bool paused}) {
    noiseBedPaused = paused;
  }

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
    noiseBedVolume = volume;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => false;

  @override
  Future<void> stopNoiseBed() async {
    stopNoiseBedCalls++;
  }
}

class FakeAudioSegment implements AudioSegment, AudioSegmentPosition {
  new({required this.hasVoice});

  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  bool hasVoice;

  @override
  Duration? playbackPosition;

  bool started = false;
  bool stopped = false;
  bool disposed = false;
  bool paused = false;

  @override
  Stream<void> get finished => _finished.stream;

  @override
  void start() {
    started = true;
  }

  @override
  void pause() {
    paused = true;
  }

  @override
  void resume() {
    paused = false;
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }
}
