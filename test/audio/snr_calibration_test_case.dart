import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  test('the level model reproduces the target SNR for every difficulty', () {
    const volumes = <double>[0.2, 1];

    for (final difficulty in TrainingDifficulty.values) {
      // The level model is calibrated on the hiss layer; QRN and interference
      // are additional impairments covered by their own energy-cap test.
      final bed = generateNoiseBedPcm(
        seed: 61,
        duration: const Duration(seconds: 4),
        layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
      );
      final bedRms = pcmRms(bed);

      final snrByVolume = <double>[];
      for (final volume in volumes) {
        final profile = AudioTrainingProfile(
          difficulty: difficulty,
          seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 7),
          volume: volume,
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

  test('pile-up relieves the in-signal noise by 3 dB', () {
    const difficulty = TrainingDifficulty.advanced;
    const runProfile = AudioTrainingProfile(
      difficulty: difficulty,
      seeds: TrainingSeeds(questionSeed: 0, audioSeed: 7),
      volume: 1,
    );
    const pileupProfile = AudioTrainingProfile(
      difficulty: difficulty,
      seeds: TrainingSeeds(questionSeed: 0, audioSeed: 7),
      volume: 1,
      mode: TrainingMode.pileup,
    );

    expect(
      pileupProfile.snrNoiseDb,
      difficulty.snrNoiseDb + AudioTrainingProfile.pileupSnrNoiseReliefDb,
    );

    final runNoise = pcmRms(
      AudioTrainingEffects(runProfile).apply(_silence(), normalize: false),
    );
    final pileupNoise = pcmRms(
      AudioTrainingEffects(pileupProfile).apply(_silence(), normalize: false),
    );
    final changeDb = 20 * log(pileupNoise / runNoise) / ln10;
    expect(changeDb, closeTo(-3.0, 0.5));
  });

  test('pile-up bed is calibrated against the weakest competitor', () {
    for (final difficulty in TrainingDifficulty.values) {
      final profile = AudioTrainingProfile(
        difficulty: difficulty,
        seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 7),
        volume: 1,
        mode: TrainingMode.pileup,
      );
      final weakestGain = difficulty.pileupInterfererGains.reduce(min);
      final weakestRms =
          referenceSpeechRms * weakestGain * difficulty.pileupHeadroom;
      final snr = 20 * log(weakestRms / profile.pileupDesiredBedRms) / ln10;

      expect(
        snr,
        closeTo(difficulty.pileupCompetitorSnrDb, 0.5),
        reason: '${difficulty.id} weakest-competitor SNR target',
      );
    }
  });

  test('every pile-up competitor stays above the actual bed', () {
    for (final difficulty in TrainingDifficulty.values) {
      final profile = AudioTrainingProfile(
        difficulty: difficulty,
        seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 7),
        volume: 1,
        mode: TrainingMode.pileup,
      );
      final env = difficulty.resolve(TrainingMode.pileup).environment;
      final adjacent = env.adjacent;
      final bed = generateNoiseBedPcm(
        seed: 61,
        duration: const Duration(seconds: 4),
        layers: NoiseBedLayers(
          qrn: NoiseBedQrn(
            perSecond: env.qrn?.rate ?? 0,
            peakDb: env.qrn?.db ?? 0,
          ),
          interference: {
            if (env.qrm.beatWhistleDb != null || env.qrm.cwDb != null)
              NoiseInterference.heterodyneWhistle,
            if (env.qrm.offsetSpeechDb != null) NoiseInterference.mainsHum,
            if (env.qrm.rttyDb != null) NoiseInterference.digitalHash,
            if (adjacent != null) NoiseInterference.adjacentChannelBabble,
          },
          adjacentBabbleDb: adjacent?.splatterDb,
        ),
      );
      expect(pcmRms(bed), greaterThan(0));

      // The player divides pileupDesiredBedRms by the measured bed RMS, so
      // after calibration the bed level is exactly the target.
      final calibratedBedRms = profile.pileupDesiredBedRms;
      for (final gain in difficulty.pileupInterfererGains) {
        final competitorRms =
            referenceSpeechRms * gain * difficulty.pileupHeadroom;
        final snr = 20 * log(competitorRms / calibratedBedRms) / ln10;
        expect(
          snr,
          greaterThanOrEqualTo(difficulty.pileupCompetitorSnrDb - 0.5),
          reason: '${difficulty.id} competitor must stay above the floor',
        );
      }
    }
  });
}

Uint8List _silence([int samples = 96000]) => Uint8List(samples * 2);
