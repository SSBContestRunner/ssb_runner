import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/training/training_profile.dart';

void main() {
  test(
    'prepares a bed and reports it for the matching difficulty/seed',
    () async {
      final renderer = _FakeRenderer();
      final prewarmer = NoiseBedPrewarmer(renderer: renderer);

      await prewarmer.prepare(
        difficulty: TrainingDifficulty.standard,
        audioSeed: 42,
      );

      expect(renderer.calls, 1);
      expect(renderer.lastDuration, const Duration(seconds: 30));
      final prepared = prewarmer.preparedFor(TrainingDifficulty.standard, 42);
      expect(prepared, isNotNull);
      expect(prepared!.rms, noiseBedReferenceRms);
      expect(prewarmer.preparedFor(TrainingDifficulty.advanced, 42), isNull);
      expect(prewarmer.preparedFor(TrainingDifficulty.standard, 43), isNull);
    },
  );

  test('re-preparing the current slot is a no-op', () async {
    final renderer = _FakeRenderer();
    final prewarmer = NoiseBedPrewarmer(renderer: renderer);

    await prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 7,
    );
    await prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 7,
    );

    expect(renderer.calls, 1);
  });

  test('a claimed random seed is handed out only once', () async {
    final renderer = _FakeRenderer();
    final prewarmer = NoiseBedPrewarmer(renderer: renderer);
    await prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 99,
    );

    expect(prewarmer.claimAudioSeed(TrainingDifficulty.standard), 99);
    expect(prewarmer.claimAudioSeed(TrainingDifficulty.standard), isNull);
    expect(prewarmer.claimAudioSeed(TrainingDifficulty.beginner), isNull);
  });

  test('preparing a new seed replaces the slot and unclaims it', () async {
    final renderer = _FakeRenderer();
    final prewarmer = NoiseBedPrewarmer(renderer: renderer);
    await prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 1,
    );
    prewarmer.claimAudioSeed(TrainingDifficulty.standard);

    await prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 2,
    );

    expect(renderer.calls, 2);
    expect(prewarmer.claimAudioSeed(TrainingDifficulty.standard), 2);
    expect(prewarmer.preparedFor(TrainingDifficulty.standard, 1), isNull);
  });

  test('cancel drops the slot and invalidates the in-flight render', () async {
    final renderer = _FakeRenderer(manual: true);
    final prewarmer = NoiseBedPrewarmer(renderer: renderer);

    final pending = prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 5,
    );
    prewarmer.cancel();
    await pending;
    renderer.complete();

    expect(prewarmer.preparedFor(TrainingDifficulty.standard, 5), isNull);
  });

  test('a repeated request for the in-flight slot reuses the render', () async {
    final renderer = _ControlledRenderer();
    final prewarmer = NoiseBedPrewarmer(renderer: renderer);

    final first = prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 7,
    );
    final second = prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 7,
    );
    expect(renderer.pending, hasLength(1));
    expect(prewarmer.isPreparing, isTrue);

    renderer.complete(0);
    await Future.wait(<Future<void>>[first, second]);

    expect(prewarmer.isPreparing, isFalse);
    expect(prewarmer.preparedFor(TrainingDifficulty.standard, 7), isNotNull);
  });

  test('a newer request supersedes an in-flight render', () async {
    final renderer = _ControlledRenderer();
    final prewarmer = NoiseBedPrewarmer(renderer: renderer);

    final stale = prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 1,
    );
    final current = prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 2,
    );
    expect(renderer.pending, hasLength(2));
    expect(prewarmer.isPreparing, isTrue);

    await stale;
    renderer.complete(0);
    await pumpEventQueue();
    expect(prewarmer.prepared, isNull);
    expect(prewarmer.isPreparing, isTrue);

    renderer.complete(1);
    await current;

    expect(prewarmer.isPreparing, isFalse);
    final prepared = prewarmer.prepared;
    expect(prepared, isNotNull);
    expect(prepared!.audioSeed, 2);
    expect(prewarmer.preparedFor(TrainingDifficulty.standard, 1), isNull);
    expect(
      prewarmer.preparedFor(TrainingDifficulty.standard, 2),
      same(prepared),
    );
  });
}

class _FakeRenderer implements NoiseBedRenderer {
  new({this.manual = false});

  final bool manual;
  int calls = 0;
  Duration? lastDuration;
  NoiseBedRenderResult? _manualResult;
  void Function()? _manualComplete;

  @override
  bool get rendersOffMainThread => true;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) {
    calls++;
    lastDuration = duration;
    final result = NoiseBedRenderResult(
      pcm: Uint8List(480),
      rms: noiseBedReferenceRms,
      offMainThread: true,
    );
    if (!manual) {
      return Future<NoiseBedRenderResult>.syncValue(result);
    }
    _manualResult = result;
    return Future<NoiseBedRenderResult>.delayed(
      const Duration(milliseconds: 50),
      () {
        _manualComplete?.call();
        return _manualResult!;
      },
    );
  }

  void complete() => _manualComplete?.call();
}

class _ControlledRenderer implements NoiseBedRenderer {
  final List<Completer<NoiseBedRenderResult>> pending =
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
    pending.add(completer);
    return completer.future;
  }

  void complete(int index) {
    pending[index].complete(
      NoiseBedRenderResult(
        pcm: Uint8List(480),
        rms: noiseBedReferenceRms,
        offMainThread: true,
      ),
    );
  }
}
