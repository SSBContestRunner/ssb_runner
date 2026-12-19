import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/audio/ssb_if_filter.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  group('SsbEllipticIfFilter', () {
    test('has 0.2 dB passband ripple and >55 dB brick-wall stopband', () {
      final filter = SsbEllipticIfFilter();
      expect(filter.sections, hasLength(8));

      for (final f in <double>[300, 400, 700, 1200, 1800, 2400, 2700]) {
        final db = 20 * math.log(filter.magnitudeAt(f)) / math.ln10;
        expect(db, inInclusiveRange(-0.25, 0.05), reason: 'passband at $f Hz');
      }

      for (final f in <double>[100, 200, 250, 3000, 3500, 5000, 8000]) {
        final db =
            20 * math.log(math.max(filter.magnitudeAt(f), 1e-12)) / math.ln10;
        expect(db, lessThan(-55.0), reason: 'stopband at $f Hz');
      }
    });

    test('suppresses out-of-band tones while passing in-band speech tones', () {
      final low = _tonePcm(150, amplitude: 0.4);
      final mid = _tonePcm(1000, amplitude: 0.4);
      final high = _tonePcm(4000, amplitude: 0.4);

      final lowOut = applySsbIfFilterPcm(low);
      final midOut = applySsbIfFilterPcm(mid);
      final highOut = applySsbIfFilterPcm(high);

      expect(pcmRms(midOut), closeTo(pcmRms(mid), 0.02));
      expect(pcmRms(lowOut), lessThan(pcmRms(midOut) * 0.01));
      expect(pcmRms(highOut), lessThan(pcmRms(midOut) * 0.01));
    });
  });

  group('SsbBasebandSimulator', () {
    test('is deterministic for a seed and differs for another seed', () {
      const cfg = SsbSimConfig(
        receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: 42)),
        qrn: SsbQrnConfig(sferic: SsbSfericConfig(rate: 3.5)),
        qrm: SsbQrmConfig(
          cw: SsbCwQrmConfig(db: -4),
          heterodyne: SsbHeterodyneConfig(db: -8),
        ),
      );
      final first = SsbBasebandSimulator(cfg)
          .renderLoopPcm(const Duration(seconds: 4));
      final second = SsbBasebandSimulator(cfg)
          .renderLoopPcm(const Duration(seconds: 4));
      final other = SsbBasebandSimulator(
        cfg.copyWith(
          receiver: const SsbReceiverConfig(
            session: SsbSessionConfig(seed: 43),
          ),
        ),
      ).renderLoopPcm(const Duration(seconds: 4));

      expect(first, orderedEquals(second));
      expect(first, isNot(orderedEquals(other)));
      expect(first.length, 4 * 24000 * 2);
    });

    test('calibrates white-noise-only floor to exact noiseFloorRms', () {
      const cfg = SsbSimConfig(
        receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: 7)),
        qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: ssbLayerOffDb)),
      );
      final pcm = SsbBasebandSimulator(cfg)
          .renderLoopPcm(const Duration(seconds: 8));
      expect(pcmRms(pcm), closeTo(noiseBedReferenceRms, 0.008));
    });

    test('cached calibration is deterministic across simulators', () {
      const cfg = SsbSimConfig(
        receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: 7)),
        qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: ssbLayerOffDb)),
      );
      final first = SsbBasebandSimulator(cfg)
          .renderLoopPcm(const Duration(seconds: 2));
      final second = SsbBasebandSimulator(cfg)
          .renderLoopPcm(const Duration(seconds: 2));

      expect(second, orderedEquals(first));
      expect(pcmRms(second), closeTo(noiseBedReferenceRms, 0.015));
    });

    test(
      'QRN produces crisp crash peaks well above the steady noise floor',
      () {
        const quietCfg = SsbSimConfig(
          receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: 19)),
          qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: ssbLayerOffDb)),
        );
        const qrnCfg = SsbSimConfig(
          receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: 19)),
          qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: 2, rate: 5)),
        );

        final quiet = SsbBasebandSimulator(quietCfg)
            .renderLoopPcm(const Duration(seconds: 8));
        final stormy = SsbBasebandSimulator(qrnCfg)
            .renderLoopPcm(const Duration(seconds: 8));

        final quietPeak = measurePcmLevel(quiet).peak;
        final stormyPeak = measurePcmLevel(stormy).peak;
        expect(stormyPeak, greaterThan(quietPeak));
        expect(stormyPeak, lessThanOrEqualTo(0.892));
      },
    );

    test('loop seam is smooth with no click', () {
      const cfg = SsbSimConfig(
        receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: 13)),
        qrm: SsbQrmConfig(
          cw: SsbCwQrmConfig(db: -3),
          heterodyne: SsbHeterodyneConfig(db: -6),
          voice: SsbVoiceQrmConfig(db: -2),
        ),
        output: SsbOutputConfig(
          adjacent: SsbAdjacentQrmConfig(db: 30, leakDb: 30),
          guard: SsbOutputGuardConfig(splatterDb: -6),
        ),
      );
      final pcm = SsbBasebandSimulator(cfg)
          .renderLoopPcm(const Duration(seconds: 6));
      final data = ByteData.sublistView(pcm);
      final count = pcm.length ~/ 2;
      var meanStep = 0.0;
      for (var i = 1; i < count; i++) {
        meanStep +=
            (data.getInt16(i * 2, Endian.little) -
                    data.getInt16((i - 1) * 2, Endian.little))
                .abs();
      }
      meanStep /= count - 1;
      final seam =
          (data.getInt16(0, Endian.little) -
                  data.getInt16((count - 1) * 2, Endian.little))
              .abs();
      expect(seam, lessThan(meanStep * 8));
    });
  });

  group('SsbChannelSession', () {
    test(
      'maps difficulty tiers to clean beginner, standard, and crowded advanced',
      () {
        SsbSimConfig cfgFor(TrainingDifficulty difficulty) =>
            SsbChannelSession.simConfigFor(
              AudioTrainingProfile(
                difficulty: difficulty,
                seeds: const TrainingSeeds(questionSeed: 1, audioSeed: 7),
                volume: 1,
              ),
            );

        final beginner = cfgFor(TrainingDifficulty.beginner);
        expect(beginner.qrn.sferic.db, greaterThan(-120.0));
        expect(beginner.qrm.cw.db, lessThanOrEqualTo(-120.0));
        expect(beginner.qrm.heterodyne.db, lessThanOrEqualTo(-120.0));
        expect(beginner.output.adjacent.db, lessThanOrEqualTo(-120.0));

        final standard = cfgFor(TrainingDifficulty.standard);
        expect(standard.qrn.sferic.db, greaterThan(-120.0));
        expect(standard.qrm.cw.db, greaterThan(-120.0));
        expect(standard.qrm.heterodyne.db, greaterThan(-120.0));
        expect(standard.output.adjacent.db, greaterThan(-120.0));
        expect(standard.qrm.rtty.db, lessThanOrEqualTo(-120.0));

        final advanced = cfgFor(TrainingDifficulty.advanced);
        expect(advanced.qrn.sferic.db, greaterThan(standard.qrn.sferic.db));
        expect(advanced.qrm.rtty.db, greaterThan(-120.0));
        expect(advanced.qrm.voice.db, greaterThan(standard.qrm.voice.db));
      },
    );

    test('calibrates resolvedBedVolume for Run and Pile-up modes', () {
      const runProfile = AudioTrainingProfile(
        difficulty: TrainingDifficulty.standard,
        seeds: TrainingSeeds(questionSeed: 1, audioSeed: 7),
        volume: 0.6,
      );
      final runSession = SsbChannelSession(
        runProfile,
        bedDuration: const Duration(seconds: 4),
      );
      expect(
        runSession.resolvedBedVolume(),
        closeTo(runProfile.bedVolume, 1e-6),
      );

      const pileupProfile = AudioTrainingProfile(
        difficulty: TrainingDifficulty.advanced,
        seeds: TrainingSeeds(questionSeed: 1, audioSeed: 7),
        volume: 0.8,
        mode: TrainingMode.pileup,
      );
      final pileupSession = SsbChannelSession(
        pileupProfile,
        bedDuration: const Duration(seconds: 4),
      );
      final actualBedRms =
          pcmRms(pileupSession.bedPcm()) * pileupSession.resolvedBedVolume();
      expect(
        actualBedRms,
        closeTo(pileupProfile.pileupDesiredBedRms * pileupProfile.volume, 1e-4),
      );
    });

    test(
      'passes incoming speech through the 300–2700 Hz elliptic IF filter',
      () {
        const profile = AudioTrainingProfile(
          difficulty: TrainingDifficulty.beginner,
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 11),
          volume: 1,
        );
        final session = SsbChannelSession(
          profile,
          bedDuration: const Duration(seconds: 2),
        );

        // Composite clip: out-of-band 120 Hz rumble + in-band 1000 Hz + out-of-band 4500 Hz.
        final raw = _compositeTonePcm(<double>[120, 1000, 4500]);
        final out = session.processIncoming(raw, sessionSeconds: 1);

        final pLow = _goertzelPower(out, 120);
        final pMid = _goertzelPower(out, 1000);
        final pHigh = _goertzelPower(out, 4500);

        expect(pMid, greaterThan(pLow * 1000));
        expect(pMid, greaterThan(pHigh * 1000));
      },
    );

    test('scales incoming speech linearly with user volume', () {
      final clip = _tonePcm(1000);
      final full = SsbChannelSession(
        const AudioTrainingProfile(
          difficulty: TrainingDifficulty.beginner,
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 7),
          volume: 1,
        ),
        bedDuration: const Duration(seconds: 2),
      ).processIncoming(clip, sessionSeconds: 0.5);

      final half = SsbChannelSession(
        const AudioTrainingProfile(
          difficulty: TrainingDifficulty.beginner,
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 7),
          volume: 0.5,
        ),
        bedDuration: const Duration(seconds: 2),
      ).processIncoming(clip, sessionSeconds: 0.5);

      expect(pcmRms(half), closeTo(pcmRms(full) * 0.5, 0.004));
    });

    test('re-normalises on the audible region and trims padded silence', () {
      final session = SsbChannelSession(
        const AudioTrainingProfile(
          difficulty: TrainingDifficulty.beginner,
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 17),
          volume: 1,
        ),
        bedDuration: const Duration(seconds: 2),
      );

      // The clip is a spoken burst followed by padding: the re-normalisation
      // must ignore the silence on both sides instead of measuring the whole
      // buffer, which would leave the speech far too loud.
      final padded = _paddedTonePcm(
        _tonePcm(1000, samples: 12000),
        totalSamples: 24000,
      );
      final out = session.processIncoming(padded, sessionSeconds: 1);

      final level = measurePcmLevel(out);
      expect(level.isSilent, isFalse);
      final burst = measurePcmLevel(Uint8List.sublistView(out, 0, 12000 * 2));
      expect(burst.rms, closeTo(referenceSpeechRms, 0.02));
      expect(level.rms, greaterThan(0.05));
    });

    test('soft-limits an over-driven clip below the output ceiling', () {
      final session = SsbChannelSession(
        const AudioTrainingProfile(
          difficulty: TrainingDifficulty.beginner,
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 17),
          volume: 1,
        ),
        bedDuration: const Duration(seconds: 2),
      );

      // Pre-levelled pile-up mixes skip the AGC, so a hot mix lands inside the
      // soft limiter instead of being normalised first.
      final hot = _tonePcm(1000, amplitude: 0.95);
      final out = session.processIncoming(
        hot,
        sessionSeconds: 1,
        options: const SsbIncomingOptions(normalize: false),
      );

      final level = measurePcmLevel(out);
      expect(level.peak, lessThanOrEqualTo(0.892));
      expect(
        level.peak,
        greaterThan(0.7),
        reason: 'the limiter compresses instead of muting the mix',
      );
    });
  });
}

/// Appends silence after [clip], like a recording padded to a fixed length.
Uint8List _paddedTonePcm(Uint8List clip, {required int totalSamples}) =>
    Uint8List(totalSamples * 2)..setRange(0, clip.length, clip);

Uint8List _tonePcm(
  double freqHz, {
  double amplitude = 0.2,
  int samples = 24000,
}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < samples; i++) {
    final v = math.sin(2 * math.pi * freqHz * i / 24000.0) * amplitude;
    data.setInt16(
      i * 2,
      (v * 32767).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return bytes;
}

Uint8List _compositeTonePcm(
  List<double> freqsHz, {
  double amplitude = 0.2,
  int samples = 24000,
}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < samples; i++) {
    var v = 0.0;
    for (final f in freqsHz) {
      v += math.sin(2 * math.pi * f * i / 24000.0);
    }
    v = v / freqsHz.length * amplitude;
    data.setInt16(
      i * 2,
      (v * 32767).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return bytes;
}

double _goertzelPower(Uint8List pcm, double freqHz) {
  final data = ByteData.sublistView(pcm);
  final count = pcm.length ~/ 2;
  final k = 2 * math.cos(2 * math.pi * freqHz / 24000.0);
  var s1 = 0.0;
  var s2 = 0.0;
  for (var i = 0; i < count; i++) {
    final s0 = data.getInt16(i * 2, Endian.little) / 32768.0 + k * s1 - s2;
    s2 = s1;
    s1 = s0;
  }
  return s1 * s1 + s2 * s2 - k * s1 * s2;
}
