import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/training/training_profile.dart';

const _profile = AudioTrainingProfile(
  difficulty: TrainingDifficulty.standard,
  volume: 1,
  questionSeed: 1,
  audioSeed: 1,
);

void main() {
  test('starts silent and fades in once the render arrives', () async {
    final renderer = _ControllableRenderer();
    final engine = _FakeEngine();
    final player = AudioPlayer(engine: engine, noiseBedRenderer: renderer);

    player.setTrainingProfile(_profile);
    await player.startPlay();
    renderer.complete();
    await pumpEventQueue();

    expect(engine.startCalls, 1);
    expect(engine.startVolume, 0.0);
    expect(engine.bedFades.last.volume, closeTo(_profile.bedVolume, 1e-9));

    player.stopPlay();
  });

  test('a render that finishes after stopPlay is discarded', () async {
    final renderer = _ControllableRenderer();
    final engine = _FakeEngine();
    final player = AudioPlayer(engine: engine, noiseBedRenderer: renderer);

    player.setTrainingProfile(_profile);
    await player.startPlay();
    player.stopPlay();
    renderer.complete();
    await pumpEventQueue();

    expect(engine.startCalls, 0);
  });

  test('a render that finishes after a profile change is discarded', () async {
    final renderer = _ControllableRenderer();
    final engine = _FakeEngine();
    final player = AudioPlayer(engine: engine, noiseBedRenderer: renderer);

    player.setTrainingProfile(_profile);
    await player.startPlay();
    player.setTrainingProfile(
      const AudioTrainingProfile(
        difficulty: TrainingDifficulty.beginner,
        volume: 1,
        questionSeed: 2,
        audioSeed: 2,
      ),
    );
    // The first render belongs to the old profile; the second is still pending.
    renderer.completeFirst();
    await pumpEventQueue();

    expect(engine.startCalls, 0);

    renderer.completeSecond();
    await pumpEventQueue();
    expect(engine.startCalls, 1);

    player.stopPlay();
  });

  test('prepared audio is consumed only by its key', () {
    final engine = _FakeEngine();
    final player = AudioPlayer(engine: engine);
    player.startPlay();

    final pcm = Uint8List(16);
    player.prepareNextAudio(pcm, key: 'next');

    expect(player.addPreparedAudio('other'), isFalse);
    expect(player.addPreparedAudio('next'), isTrue);
    expect(engine.createdPcm.single, pcm);
    expect(player.addPreparedAudio('next'), isFalse);

    player.stopPlay();
  });

  test('stopPlay discards the prepared slot', () {
    final engine = _FakeEngine();
    final player = AudioPlayer(engine: engine);
    player.startPlay();
    player.prepareNextAudio(Uint8List(16), key: 'next');
    player.stopPlay();

    expect(player.addPreparedAudio('next'), isFalse);
    expect(engine.createdPcm, isEmpty);
  });

  group('first-question bed sync gate', () {
    test('waits for the bed before starting a received segment', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        noiseBedRenderer: renderer,
        gateFirstSegmentOnBed: true,
      );

      player.setTrainingProfile(_profile);
      await player.startPlay();
      player.addAudioData(Uint8List(8));
      await pumpEventQueue();

      expect(engine.createdPcm, isEmpty);

      renderer.complete();
      await pumpEventQueue();

      expect(engine.createdPcm, hasLength(1));
      player.stopPlay();
    });

    test('releases the segment after the 300 ms bound', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        noiseBedRenderer: renderer,
        gateFirstSegmentOnBed: true,
      );

      player.setTrainingProfile(_profile);
      await player.startPlay();
      player.addAudioData(Uint8List(8));

      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(engine.createdPcm, hasLength(1));
      player.stopPlay();
    });

    test('own transmission never waits for the bed', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        noiseBedRenderer: renderer,
        gateFirstSegmentOnBed: true,
      );

      player.setTrainingProfile(_profile);
      await player.startPlay();
      await pumpEventQueue();
      player.addAudioData(Uint8List(8), isMyAudio: true);

      await pumpEventQueue();

      expect(engine.createdPcm, hasLength(1));
      player.stopPlay();
    });

    test('a paused gate re-queues the segment for resume', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        noiseBedRenderer: renderer,
        gateFirstSegmentOnBed: true,
      );

      player.setTrainingProfile(_profile);
      await player.startPlay();
      player.addAudioData(Uint8List(8));
      await pumpEventQueue();
      expect(engine.createdPcm, isEmpty);

      player.pause();
      renderer.complete();
      await pumpEventQueue();

      expect(engine.createdPcm, isEmpty);

      player.resume();
      await pumpEventQueue();

      expect(engine.createdPcm, hasLength(1));
      player.stopPlay();
    });
  });
}

class _ControllableRenderer implements NoiseBedRenderer {
  final List<Completer<NoiseBedRenderResult>> _pending =
      <Completer<NoiseBedRenderResult>>[];

  @override
  bool get rendersOffMainThread => true;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) {
    final completer = Completer<NoiseBedRenderResult>();
    _pending.add(completer);
    return completer.future;
  }

  void completeFirst() => _completeAt(0);

  void completeSecond() => _completeAt(1);

  void complete() => _completeAt(0);

  void _completeAt(int index) {
    if (index >= _pending.length) {
      return;
    }
    _pending[index].complete(
      NoiseBedRenderResult(
        pcm: Uint8List(4800),
        rms: noiseBedReferenceRms,
        offMainThread: false,
      ),
    );
  }
}

class _FakeEngine implements AudioEngine {
  int startCalls = 0;
  double startVolume = -1;
  final List<Uint8List> createdPcm = <Uint8List>[];
  final List<({double volume, Duration time})> bedFades = [];

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    createdPcm.add(pcm);
    return _FakeSegment();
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
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async {
    startCalls++;
    startVolume = volume;
    return true;
  }

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused(bool paused) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
    bedFades.add((volume: volume, time: time));
  }

  @override
  Future<void> stopNoiseBed() async {}
}

class _FakeSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  Stream<void> get finished => _finished.stream;

  @override
  bool get hasVoice => true;

  @override
  void start() {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }
}
