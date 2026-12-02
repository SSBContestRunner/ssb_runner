import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/training/training_profile.dart';

void main() {
  test('the level model reproduces the target SNR for every difficulty', () {
    const volumes = <double>[0.2, 1.0];

    for (final difficulty in TrainingDifficulty.values) {
      // The level model is calibrated on the hiss layer; QRN and interference
      // are additional impairments covered by their own energy-cap test.
      final bed = generateNoiseBedPcm(
        seed: 61,
        duration: const Duration(seconds: 4),
        qrnPerSecond: 0,
      );
      final bedRms = pcmRms(bed);

      final snrByVolume = <double>[];
      for (final volume in volumes) {
        final profile = AudioTrainingProfile(
          difficulty: difficulty,
          volume: volume,
          questionSeed: 0,
          audioSeed: 7,
        );
        final effects = AudioTrainingEffects(profile);
        final clipNoise = pcmRms(effects.apply(_silence(), normalize: false));
        final bedNoise = bedRms * profile.noiseBedGain * volume;
        final totalNoise = sqrt(clipNoise * clipNoise + bedNoise * bedNoise);
        final speech = referenceSpeechRms * volume;
        final snr = 20 * log(speech / totalNoise) / ln10;

        expect(
          snr,
          closeTo(difficulty.targetSnrDb, 1.0),
          reason: '${difficulty.id} at volume $volume',
        );
        snrByVolume.add(snr);
      }

      // The operator volume scales speech and noise together, so it must not
      // change the training difficulty.
      expect((snrByVolume[0] - snrByVolume[1]).abs(), lessThan(0.5));
    }
  });
}

Uint8List _silence([int samples = 96000]) => Uint8List(samples * 2);
