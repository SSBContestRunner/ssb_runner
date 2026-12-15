import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_check_service.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';

/// Engine whose segments stay silent until the test finishes them.
class _FakeEngine implements AudioEngine {
  new({this.hasVoice = true, this.throwOnCreate = false});

  bool hasVoice;
  bool throwOnCreate;
  final List<Uint8List> createdPcm = <Uint8List>[];
  final List<_FakeSegment> segments = <_FakeSegment>[];

  @override
  bool isInitialized = true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    if (throwOnCreate) {
      throw StateError('voice pool exhausted');
    }
    createdPcm.add(pcm);
    final segment = _FakeSegment(hasVoice: hasVoice);
    segments.add(segment);
    return segment;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      false;

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => false;

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}

class _FakeSegment implements AudioSegment {
  new({required this.hasVoice});

  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  bool hasVoice;

  bool started = false;
  bool disposed = false;

  @override
  Stream<void> get finished => _finished.stream;

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }

  @override
  void start() => started = true;

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

/// Waits until an asynchronous asset load has produced its observable effect.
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
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(resetAudioCachesForTest);
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    resetAudioCachesForTest();
  });

  test(
    'plays the shipped sample clip and reports the tap as playing',
    () async {
      final engine = _FakeEngine();
      final service = AudioCheckService(engine: engine);

      final playing = service.play();
      await _waitFor(
        () => engine.segments.isNotEmpty,
        'no segment was created',
      );

      expect(service.isPlaying, isTrue);
      expect(engine.segments, hasLength(1));
      expect(engine.segments.single.started, isTrue);
      expect(engine.createdPcm.single, isNotEmpty);

      engine.segments.single.finish();
      expect(await playing, isTrue);
      expect(service.isPlaying, isFalse);
      expect(engine.segments.single.disposed, isTrue);
    },
  );

  test('a second tap while the sample is audible is ignored', () async {
    final engine = _FakeEngine();
    final service = AudioCheckService(engine: engine);
    final playing = service.play();
    await _waitFor(() => engine.segments.isNotEmpty, 'no segment was created');

    expect(await service.play(), isFalse);
    expect(engine.segments, hasLength(1));

    engine.segments.single.finish();
    expect(await playing, isTrue);
    // The flag is released again for the next tap.
    expect(service.isPlaying, isFalse);
  });

  test('a broken install falls back to the generated test tone', () async {
    // Nothing can be read from the asset bundle, so the clip load comes back
    // empty and the service must synthesise its own sample.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async => null);

    final engine = _FakeEngine();
    final service = AudioCheckService(engine: engine);
    final playing = service.play();
    await _waitFor(() => engine.segments.isNotEmpty, 'no segment was created');

    expect(engine.createdPcm.single.length, generateTestTonePcm().length);

    engine.segments.single.finish();
    expect(await playing, isTrue);
  });

  test('a segment without a voice reports failure and is disposed', () async {
    final engine = _FakeEngine(hasVoice: false);
    final service = AudioCheckService(engine: engine);

    expect(await service.play(), isFalse);
    expect(engine.segments.single.disposed, isTrue);
    expect(service.isPlaying, isFalse);
  });

  test('an engine that cannot create a segment reports failure', () async {
    final engine = _FakeEngine(throwOnCreate: true);
    final service = AudioCheckService(engine: engine);

    expect(await service.play(), isFalse);
    expect(service.isPlaying, isFalse);
  });

  test(
    'an uninitialized engine reports failure without touching assets',
    () async {
      final engine = _FakeEngine()..isInitialized = false;
      final service = AudioCheckService(engine: engine);

      expect(await service.play(), isFalse);
      expect(engine.createdPcm, isEmpty);
      expect(service.isPlaying, isFalse);
    },
  );
}
