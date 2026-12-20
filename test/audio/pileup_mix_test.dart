import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/mix_pileup.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/contest_run/new/contest_pileup_composer.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';

const int _sampleRate = 24000;

Uint8List _tone({
  required int samples,
  required int amplitude,
  double frequency = 1000,
}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(
      index * 2,
      (sin(2 * pi * frequency * index / _sampleRate) * amplitude).round(),
      Endian.little,
    );
  }
  return bytes;
}

void main() {
  test(
    'the target keeps full gain instead of being divided by caller count',
    () {
      final target = _tone(samples: 480, amplitude: 1000);
      final interferer = PileupInterferer(
        pcm: _tone(samples: 480, amplitude: 1000),
        gain: 1,
        slot: const PileupSlot(offsetSamples: 240),
      );

      final mixed = mixPileup(target, [interferer]);

      final data = ByteData.sublistView(mixed);
      var targetPeak = 0;
      for (var index = 0; index < 240; index++) {
        targetPeak = max(
          targetPeak,
          data.getInt16(index * 2, Endian.little).abs(),
        );
      }
      // A plain ~/2 average would halve this.
      expect(targetPeak, greaterThan(900));
    },
  );

  test('overlapping channels sum linearly, not through tanh', () {
    final target = _tone(samples: 480, amplitude: 10000);
    final interferer = PileupInterferer(
      pcm: _tone(samples: 480, amplitude: 10000),
      gain: 1,
    );

    final mixed = mixPileup(target, [interferer]);

    final data = ByteData.sublistView(mixed);
    var peak = 0;
    for (var index = 0; index < 480; index++) {
      peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
    }
    // 10000 + 10000, well below the -1 dBFS guard.
    expect(peak, closeTo(20000, 600));
  });

  test('the final peak guard scales instead of clipping', () {
    final target = _tone(samples: 480, amplitude: 20000);
    final interferer = PileupInterferer(
      pcm: _tone(samples: 480, amplitude: 20000),
      gain: 1,
    );

    final mixed = mixPileup(target, [interferer]);

    final data = ByteData.sublistView(mixed);
    var peak = 0;
    for (var index = 0; index < 480; index++) {
      peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
    }
    expect(peak, lessThanOrEqualTo((pileupPeakCeiling * 32767).ceil()));
    expect(peak, greaterThan(28000));
  });

  test('interferers are offset in time', () {
    final target = Uint8List(40);
    final interferer = PileupInterferer(
      pcm: _tone(samples: 40, amplitude: 2000),
      gain: 1,
      slot: const PileupSlot(offsetSamples: 4),
    );

    final mixed = mixPileup(target, [interferer]);

    final data = ByteData.sublistView(mixed);
    expect(data.getInt16(0, Endian.little), 0);
    // The interferer starts at sample 4; its own sample 2 (a non-zero point on
    // the tone) lands at output sample 6.
    expect(data.getInt16(6 * 2, Endian.little).abs(), greaterThan(0));
  });

  test('two different interferer frequencies both survive the linear sum', () {
    final target = Uint8List(4800 * 2);
    final low = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 6000, frequency: 800),
      gain: 0.7,
    );
    final high = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 6000, frequency: 1800),
      gain: 0.7,
    );

    final mixed = mixPileup(target, [low, high]);
    final data = ByteData.sublistView(mixed);
    final lowPower = _goertzel(data, 4800, 800 / _sampleRate);
    final highPower = _goertzel(data, 4800, 1800 / _sampleRate);

    expect(lowPower, greaterThan(0));
    expect(highPower, greaterThan(0));
    // Equal amplitudes and gains must stay within 3 dB of each other; a
    // nonlinear mixing law would unbalance or suppress one of them.
    final balanceDb = 10 * log(lowPower / highPower) / ln10;
    expect(balanceDb.abs(), lessThan(3.0));

    var peak = 0;
    for (var index = 0; index < 4800; index++) {
      peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
    }
    // Two 6000-amplitude tones at 0.7 gain add up to about 8400, so a peak
    // above 8000 proves the sum is linear rather than compressed.
    expect(peak, greaterThan(8000));
    expect(peak, lessThanOrEqualTo((pileupPeakCeiling * 32767).ceil()));
  });

  test('a frequency offset moves the interferer into its own slot', () {
    final target = Uint8List(4800 * 2);
    final interferer = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 6000, frequency: 1000),
      gain: 1,
      slot: const PileupSlot(frequencyOffsetHz: 400),
    );

    final mixed = mixPileup(target, [interferer]);
    final data = ByteData.sublistView(mixed);

    final oldPower = _goertzel(data, 4800, 1000 / _sampleRate);
    final newPower = _goertzel(data, 4800, 1400 / _sampleRate);
    expect(newPower, greaterThan(oldPower * 4));
  });

  test('the limiter protects peaks without scaling the whole mix', () {
    // Two seconds of target, only 200 ms of interferer. The old whole-buffer
    // scale-down would attenuate even the part where the target speaks alone,
    // which is exactly what used to drop the target's SNR.
    final target = _tone(samples: 48000, amplitude: 25000);
    final interferer = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 25000),
      gain: 1,
      slot: const PileupSlot(offsetSamples: 24000),
    );

    final mixed = mixPileup(target, [interferer]);

    final before = _rmsRange(target, 1000, 18000);
    final after = _rmsRange(mixed, 1000, 18000);
    final changeDb = 20 * log(after / before) / ln10;
    expect(changeDb.abs(), lessThan(1.0));

    var peak = 0;
    final data = ByteData.sublistView(mixed);
    for (var index = 0; index < mixed.length ~/ 2; index++) {
      peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
    }
    expect(peak, lessThanOrEqualTo((pileupPeakCeiling * 32767).ceil()));
  });

  test('every station fades in instead of clicking', () {
    final interferer = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 20000),
      gain: 1,
    );

    final mixed = mixPileup(Uint8List(0), [interferer]);
    final data = ByteData.sublistView(mixed);
    final peak = _peak(data, 4800);

    expect(data.getInt16(0, Endian.little), 0);
    expect(data.getInt16(20 * 2, Endian.little).abs(), lessThan(peak ~/ 2));
  });

  test('speech-rate jitter shortens a station before mixing', () {
    final interferer = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 6000),
      gain: 1,
      speechRate: 1.2,
    );

    final mixed = mixPileup(Uint8List(0), [interferer]);
    expect(mixed.length ~/ 2, closeTo((4800 / 1.2).floor(), 2));
  });

  test('each interferer starts in its own slot after the target', () {
    final target = _tone(samples: 2400, amplitude: 8000);
    final interferers = [
      PileupInterferer(
        pcm: _tone(samples: 2400, amplitude: 8000),
        gain: 0.8,
        slot: const PileupSlot(offsetSamples: 480),
      ),
      PileupInterferer(
        pcm: _tone(samples: 2400, amplitude: 8000),
        gain: 0.8,
        slot: const PileupSlot(offsetSamples: 960),
      ),
    ];

    final mixed = mixPileup(target, interferers);
    final targetData = ByteData.sublistView(target);
    final mixedData = ByteData.sublistView(mixed);

    // Samples 400–480 are past the target's fade-in and before the first
    // interferer, so the target has an undisturbed copyable window.
    for (var index = 400; index < 480; index++) {
      expect(
        mixedData.getInt16(index * 2, Endian.little),
        targetData.getInt16(index * 2, Endian.little),
      );
    }
  });

  test('the same inputs produce identical bytes', () {
    final target = _tone(samples: 2400, amplitude: 8000);
    PileupInterferer interferer() => PileupInterferer(
      pcm: _tone(samples: 2400, amplitude: 6000, frequency: 900),
      gain: 0.8,
      speechRate: 1.02,
      slot: const PileupSlot(frequencyOffsetHz: 400, offsetSamples: 480),
    );

    expect(
      mixPileup(target, [interferer()]),
      mixPileup(target, [interferer()]),
    );
  });

  test('the difficulty presets follow the pile-up design table', () {
    const expectedGaps = {
      TrainingDifficulty.beginner: (500, 800),
      TrainingDifficulty.standard: (350, 600),
      TrainingDifficulty.advanced: (250, 450),
    };
    for (final difficulty in TrainingDifficulty.values) {
      final (minGapMs, maxGapMs) = expectedGaps[difficulty]!;
      expect(difficulty.pileupMinGapMs, minGapMs);
      expect(difficulty.pileupMaxGapMs, maxGapMs);
      expect(difficulty.pileupInterfererGains, isNotEmpty);
      for (final gain in difficulty.pileupInterfererGains) {
        expect(gain, inInclusiveRange(0.60, 0.90));
      }
      expect(difficulty.pileupHeadroom, inInclusiveRange(0.80, 1.0));
      expect(difficulty.pileupSpeedSpread, inInclusiveRange(0.03, 0.08));
      expect(difficulty.pileupTimbreDb, greaterThan(0));
      expect(difficulty.pileupLetterGapSamples, greaterThan(0));
      expect(difficulty.pileupFrequencyOffsetHz, inInclusiveRange(0, 60));
      expect(difficulty.pileupCompetitorSnrDb, greaterThanOrEqualTo(6));
    }
    final standardEnv = TrainingDifficulty.standard
        .resolve(TrainingMode.pileup)
        .environment;
    final advancedEnv = TrainingDifficulty.advanced
        .resolve(TrainingMode.pileup)
        .environment;
    expect(standardEnv.adjacent?.stationDb, 28);
    expect(standardEnv.adjacent?.leakDb, 33);
    expect(standardEnv.adjacent?.splatterDb, -6);
    expect(advancedEnv.adjacent?.stationDb, 34);
    expect(advancedEnv.adjacent?.leakDb, 35);
    expect(advancedEnv.adjacent?.splatterDb, -3);
    expect(
      TrainingDifficulty.beginner
          .resolve(TrainingMode.pileup)
          .environment
          .adjacent,
      isNull,
    );
  });

  test(
    'the interferer gain ladder is ordered from near-target to quietest',
    () {
      for (final difficulty in TrainingDifficulty.values) {
        final gains = difficulty.pileupInterfererGains;
        for (var index = 1; index < gains.length; index++) {
          expect(gains[index], lessThanOrEqualTo(gains[index - 1]));
        }
        expect(gains.first, lessThan(1.0));
      }
    },
  );

  test('timbre tilt and per-station QSB keep the clip length', () {
    final source = _tone(samples: 2400, amplitude: 8000, frequency: 900);
    final tilted = applyTimbreTilt(source, gainDb: 4);
    expect(tilted.length, source.length);

    final faded = applyQsbEnvelope(
      source,
      const QsbEnvelope(depth: 0.22, rate: 1, phase: 1.2),
    );
    expect(faded.length, source.length);
    expect(
      faded,
      applyQsbEnvelope(
        source,
        const QsbEnvelope(depth: 0.22, rate: 1, phase: 1.2),
      ),
    );
  });

  test('the quietest competitor stays within 3 dB of the target', () {
    for (final difficulty in TrainingDifficulty.values) {
      final deepestDb = 20 * log(difficulty.pileupInterfererGains.last) / ln10;
      expect(
        deepestDb,
        greaterThanOrEqualTo(-3.0),
        reason: '${difficulty.id} copyable-window level',
      );
    }
  });

  test('a small carrier offset keeps the station level within 1 dB', () {
    final source = _tone(samples: 9600, amplitude: 8000, frequency: 700);
    final shifted = frequencyShiftPcm(source, shiftHz: 50, bandLimit: false);
    final before = measurePcmLevel(source).rms;
    final after = measurePcmLevel(shifted).rms;
    final changeDb = 20 * log(after / before) / ln10;

    expect(changeDb.abs(), lessThan(1.0));
  });

  test('near-simultaneous pile-up stays below the peak ceiling', () {
    const difficulty = TrainingDifficulty.advanced;
    final headroom = difficulty.pileupHeadroom;
    final target = normalizeSpeechPcm(
      _tone(samples: 9600, amplitude: 12000, frequency: 700),
      targetRms: referenceSpeechRms * headroom,
      peakCeiling: 0.95,
    );
    final interferers = <PileupInterferer>[];
    for (
      var index = 1;
      index <= difficulty.pileupInterfererGains.length;
      index++
    ) {
      final gain = difficulty.pileupInterfererGains[index - 1];
      final pcm = normalizeSpeechPcm(
        _tone(samples: 9600, amplitude: 12000, frequency: 700 + index * 110),
        targetRms: referenceSpeechRms * gain * headroom,
        peakCeiling: 0.95,
      );
      interferers.add(
        PileupInterferer(
          pcm: pcm,
          gain: 1,
          // Explicit fixed offsets keep the overlap stress independent of the
          // random per-round gaps.
          slot: PileupSlot(offsetSamples: 3600 * index),
        ),
      );
    }

    final mixed = mixPileup(target, interferers);
    final data = ByteData.sublistView(mixed);
    var peak = 0;
    for (var index = 0; index < mixed.length ~/ 2; index++) {
      peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
    }
    expect(peak, lessThanOrEqualTo((pileupPeakCeiling * 32767).ceil()));

    // The target's short solo lead must survive untouched: the limiter should
    // not scale the part before the first competitor enters. Start after the
    // 15 ms fade-in (360 samples) and stop before 150 ms (3600 samples).
    final soloBefore = _rmsRange(target, 400, 1200);
    final soloAfter = _rmsRange(mixed, 400, 1200);
    final changeDb = 20 * log(soloAfter / soloBefore) / ln10;
    expect(changeDb.abs(), lessThan(0.5));
  });

  test(
    'ContestPileupComposer returns single-caller audio without mixing',
    () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final composer = ContestPileupComposer(
        loader: _SingleStationLoader(),
        settings: AppSettings(prefs: prefs),
        audioSeed: 42,
        difficulty: TrainingDifficulty.standard.resolve(TrainingMode.pileup),
      );

      final pcm = await composer.compose(const ['K1ABC'], const ['US']);

      expect(pcm, isNotNull);
      expect(pcm, isNotEmpty);
    },
  );
}

class _SingleStationLoader extends AudioLoader {
  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async => [_tone(samples: 2400, amplitude: 12000)];
}

double _rmsRange(Uint8List pcm, int start, int end) {
  final data = ByteData.sublistView(pcm);
  var sumSquares = 0.0;
  for (var index = start; index < end; index++) {
    final value = data.getInt16(index * 2, Endian.little) / 32768.0;
    sumSquares += value * value;
  }
  return sqrt(sumSquares / (end - start));
}

int _peak(ByteData data, int count) {
  var peak = 0;
  for (var index = 0; index < count; index++) {
    peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
  }
  return peak;
}

double _goertzel(ByteData data, int count, double normalizedFrequency) {
  final coefficient = 2 * cos(2 * pi * normalizedFrequency);
  var s1 = 0.0;
  var s2 = 0.0;
  for (var index = 0; index < count; index++) {
    final s0 = data.getInt16(index * 2, Endian.little) + coefficient * s1 - s2;
    s2 = s1;
    s1 = s0;
  }
  return s1 * s1 + s2 * s2 - coefficient * s1 * s2;
}
