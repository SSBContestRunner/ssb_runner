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
}

class _FakeRenderer implements NoiseBedRenderer {
  _FakeRenderer({this.manual = false});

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
      return Future<NoiseBedRenderResult>.value(result);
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
