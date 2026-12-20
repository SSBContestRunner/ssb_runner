import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

const _profile = AudioTrainingProfile(
  difficulty: TrainingDifficulty.standard,
  seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
  volume: 1,
);

void main() {
  test('starts silent and fades in once the render arrives', () async {
    final renderer = _ControllableRenderer();
    final engine = _FakeEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: renderer),
    )..setTrainingProfile(_profile);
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
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: renderer),
    )..setTrainingProfile(_profile);
    await player.startPlay();
    player.stopPlay();
    renderer.complete();
    await pumpEventQueue();

    expect(engine.startCalls, 0);
  });

  test('a render that finishes after a profile change is discarded', () async {
    final renderer = _ControllableRenderer();
    final engine = _FakeEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: renderer),
    )..setTrainingProfile(_profile);
    await player.startPlay();
    player.setTrainingProfile(
      const AudioTrainingProfile(
        difficulty: TrainingDifficulty.beginner,
        seeds: TrainingSeeds(questionSeed: 2, audioSeed: 2),
        volume: 1,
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
    unawaited(player.startPlay());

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
    unawaited(player.startPlay());
    player
      ..prepareNextAudio(Uint8List(16), key: 'next')
      ..stopPlay();

    expect(player.addPreparedAudio('next'), isFalse);
    expect(engine.createdPcm, isEmpty);
  });

  group('first-question bed sync gate', () {
    test('waits for the bed before starting a received segment', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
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
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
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
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
      await player.startPlay();
      await pumpEventQueue();
      player.addAudioData(
        Uint8List(8),
        clip: const AudioClipOptions(isMyAudio: true),
      );

      await pumpEventQueue();

      expect(engine.createdPcm, hasLength(1));
      player.stopPlay();
    });

    test('the gate counts as playing until the bed releases it', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
      await player.startPlay();
      player.addAudioData(Uint8List(8));
      await pumpEventQueue();

      expect(player.isPlaying(), isTrue);
      var idle = false;
      unawaited(player.waitUntilIdle().then((_) => idle = true));
      await pumpEventQueue();
      expect(idle, isFalse);

      renderer.complete();
      await pumpEventQueue();

      expect(engine.createdPcm, hasLength(1));
      expect(idle, isFalse);

      engine.finishLast();
      await pumpEventQueue();
      expect(idle, isTrue);
      expect(player.isPlaying(), isFalse);
      player.stopPlay();
    });

    test(
      'a reset during the gate unblocks the wait and the next segment',
      () async {
        final renderer = _ControllableRenderer();
        final engine = _FakeEngine();
        final player = AudioPlayer(
          engine: engine,
          bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
        )..setTrainingProfile(_profile);
        await player.startPlay();
        player.addAudioData(Uint8List(8));
        await pumpEventQueue();
        expect(player.isPlaying(), isTrue);

        var idle = false;
        unawaited(player.waitUntilIdle().then((_) => idle = true));

        player.resetStream();
        expect(player.isPlaying(), isFalse);
        await pumpEventQueue();
        expect(idle, isTrue);

        // The new stream must not be blocked by the stale gate.
        player.addAudioData(Uint8List(8));
        await pumpEventQueue();
        expect(engine.createdPcm, isEmpty);

        renderer.complete();
        await pumpEventQueue();
        expect(engine.createdPcm, hasLength(1));
        player.stopPlay();
      },
    );

    test('a stop and immediate restart still builds a bed', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
      await player.startPlay();
      expect(renderer.pendingCount, 1);

      player.stopPlay();
      await player.startPlay();
      await pumpEventQueue();
      // A new session must not be blocked by the previous, still running build.
      expect(renderer.pendingCount, 2);

      // The new session's first segment waits on its own gap.
      player.addAudioData(Uint8List(8));
      await pumpEventQueue();

      renderer.completeFirst();
      await pumpEventQueue();
      expect(engine.startCalls, 0);
      expect(engine.createdPcm, isEmpty);

      renderer.completeSecond();
      await pumpEventQueue();
      expect(engine.startCalls, 1);
      expect(engine.createdPcm, hasLength(1));
      player.stopPlay();
    });

    test('stopping during the gate ends the wait immediately', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
      await player.startPlay();
      player.addAudioData(Uint8List(8));
      await pumpEventQueue();
      expect(player.isPlaying(), isTrue);

      var idle = false;
      unawaited(player.waitUntilIdle().then((_) => idle = true));
      await pumpEventQueue();
      expect(idle, isFalse);

      player.stopPlay();
      expect(player.isPlaying(), isFalse);
      await pumpEventQueue();
      expect(idle, isTrue);

      // The abandoned render must not start a segment for the stopped session.
      renderer.complete();
      await pumpEventQueue();
      expect(engine.createdPcm, isEmpty);
    });

    test('a paused gate re-queues the segment for resume', () async {
      final renderer = _ControllableRenderer();
      final engine = _FakeEngine();
      final player = AudioPlayer(
        engine: engine,
        bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
      )..setTrainingProfile(_profile);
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

  group('LoopSourceSlot', () {
    test('merges concurrent uploads of the same buffer', () async {
      var loads = 0;
      final slot = LoopSourceSlot<String>(
        load: (pcm) async {
          loads++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return 'source';
        },
        dispose: (source) async {},
      );

      final pcm = Uint8List(4);
      final results = await Future.wait(<Future<String?>>[
        slot.obtain(pcm),
        slot.obtain(pcm),
      ]);

      expect(results, <String?>['source', 'source']);
      expect(loads, 1);
    });

    test('a later start of the cached buffer needs no upload', () async {
      var loads = 0;
      final slot = _countingSlot(() => loads++);

      final pcm = Uint8List(4);
      await slot.obtain(pcm);
      await slot.obtain(pcm);

      expect(loads, 1);
      expect(slot.cached, 'source');
    });

    test('a different buffer replaces and disposes the old source', () async {
      final disposed = <String>[];
      var loads = 0;
      final slot = LoopSourceSlot<String>(
        load: (pcm) async => 'source-${++loads}',
        dispose: (source) async => disposed.add(source),
      );

      await slot.obtain(Uint8List(4));
      await slot.obtain(Uint8List(8));

      expect(disposed, <String>['source-1']);
      expect(slot.cached, 'source-2');
    });

    test('a source that is still playing survives a replacement', () async {
      final disposed = <String>[];
      var loads = 0;
      final slot = LoopSourceSlot<String>(
        load: (pcm) async => 'source-${++loads}',
        dispose: (source) async => disposed.add(source),
        isActive: (source) => source == 'source-1',
      );

      await slot.obtain(Uint8List(4));
      await slot.obtain(Uint8List(8));

      expect(disposed, isEmpty);
      expect(slot.cached, 'source-2');
    });
  });
}

LoopSourceSlot<String> _countingSlot(void Function() onLoad) {
  return LoopSourceSlot<String>(
    load: (pcm) async {
      onLoad();
      return 'source';
    },
    dispose: (source) async {},
  );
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

  int get pendingCount => _pending.length;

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
  final List<_FakeSegment> segments = <_FakeSegment>[];
  final List<({double volume, Duration time})> bedFades = [];

  void finishLast() {
    if (segments.isNotEmpty) {
      segments.last.finish();
    }
  }

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    createdPcm.add(pcm);
    final segment = _FakeSegment();
    segments.add(segment);
    return segment;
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
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
    bedFades.add((volume: volume, time: time));
  }

  @override
  Future<void> stopNoiseBed() async {}
}

class _FakeSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }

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
