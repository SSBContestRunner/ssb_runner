import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';

/// RMS of the tail of a rendered block sequence.
double _steadyRms(
  SsbBasebandSimulator sim, {
  int blocks = 60,
  int blockSize = 256,
}) {
  var sumSquares = 0.0;
  var count = 0;
  for (var block = 0; block < blocks; block++) {
    final samples = sim.generateBlock(blockSize);
    if (block < blocks ~/ 3) {
      continue; // let the IF filter and the AGC envelope settle
    }
    for (final value in samples) {
      sumSquares += value * value;
      count++;
    }
  }
  return sqrt(sumSquares / count);
}

double _peakOf(
  SsbBasebandSimulator sim, {
  int blocks = 40,
  int blockSize = 256,
}) {
  var peak = 0.0;
  for (var block = 0; block < blocks; block++) {
    for (final value in sim.generateBlock(blockSize)) {
      final magnitude = value.abs();
      if (magnitude > peak) peak = magnitude;
    }
  }
  return peak;
}

void main() {
  group('SsbSimConfig serialisation', () {
    test('an unknown sideband name falls back to USB', () {
      final json = const SsbSimConfig(
        receiver: SsbReceiverConfig(
          session: SsbSessionConfig(sideband: SsbSideband.lsb),
        ),
      ).toJson()..['sideband'] = 'data';

      final restored = SsbSimConfig.fromJson(json);

      expect(restored.receiver.session.sideband, SsbSideband.usb);
      expect(restored.sampleRate, 24000);
    });

    test('copyWith replaces only the requested sub-configs', () {
      const original = SsbSimConfig(
        receiver: SsbReceiverConfig(
          passband: SsbPassbandConfig(noiseFloorRms: 0.13),
        ),
        qrn: SsbQrnConfig(sferic: SsbSfericConfig(rate: 5)),
      );

      final seeded = original.copyWith(
        receiver: SsbReceiverConfig(
          session: const SsbSessionConfig(
            seed: 4242,
            sideband: SsbSideband.lsb,
          ),
          passband: original.receiver.passband,
        ),
      );

      expect(seeded.receiver.session.seed, 4242);
      expect(seeded.receiver.session.sideband, SsbSideband.lsb);
      expect(seeded.qrn.sferic.rate, 5);
      expect(seeded.receiver.passband.noiseFloorRms, 0.13);
      // Untouched sub-configs keep their values, so the default seed stays.
      expect(
        original
            .copyWith(qrn: const SsbQrnConfig(sferic: SsbSfericConfig(rate: 1)))
            .receiver
            .session
            .seed,
        original.receiver.session.seed,
      );
    });
  });

  group('optional audio AGC', () {
    test('lifts a quiet floor towards the -18 dBFS target', () {
      const quiet = SsbSimConfig(
        receiver: SsbReceiverConfig(
          passband: SsbPassbandConfig(noiseFloorRms: 0.05),
        ),
        qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: ssbLayerOffDb, rate: 0)),
      );

      final withoutAgc = _steadyRms(SsbBasebandSimulator(quiet));
      final withAgc = _steadyRms(
        SsbBasebandSimulator(
          quiet.copyWith(
            output: const SsbOutputConfig(
              guard: SsbOutputGuardConfig(enableAgc: true),
            ),
          ),
        ),
      );

      expect(withAgc, greaterThan(withoutAgc * 2));
      // 10^(-18/20) = 0.126; the envelope converges near it.
      expect(withAgc, closeTo(0.126, 0.05));
    });

    test('keeps a very loud floor below full scale', () {
      const loud = SsbSimConfig(
        receiver: SsbReceiverConfig(
          passband: SsbPassbandConfig(noiseFloorRms: 0.95),
        ),
      );

      final withoutAgc = _peakOf(SsbBasebandSimulator(loud));
      final withAgc = _peakOf(
        SsbBasebandSimulator(
          loud.copyWith(
            output: const SsbOutputConfig(
              guard: SsbOutputGuardConfig(enableAgc: true),
            ),
          ),
        ),
      );

      // The unprocessed floor runs well past full scale; the AGC plus its
      // soft clip must stay inside it.
      expect(withoutAgc, greaterThan(1.0));
      expect(withAgc, lessThanOrEqualTo(1.0 + 1e-9));
    });
  });

  group('time-budgeted render', () {
    const config = SsbSimConfig(
      qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: ssbLayerOffDb, rate: 0)),
    );

    test(
      'matches the synchronous bytes when yielding to an idle callback',
      () async {
        const duration = Duration(milliseconds: 400);
        var probes = 0;

        final sync = SsbBasebandSimulator(config).renderLoopPcm(duration);
        final async = await SsbBasebandSimulator(config).renderLoopPcmAsync(
          duration,
          budget: Duration.zero,
          isAudioActive: () {
            probes++;
            return false;
          },
        );

        expect(probes, greaterThan(0));
        expect(async, sync);
      },
    );

    test(
      'gives the audio callback a real gap while a voice is playing',
      () async {
        const duration = Duration(milliseconds: 40);
        var probes = 0;
        final watch = Stopwatch()..start();

        final bytes = await SsbBasebandSimulator(config).renderLoopPcmAsync(
          duration,
          budget: Duration.zero,
          isAudioActive: () {
            probes++;
            return true;
          },
        );
        watch.stop();

        expect(bytes.length, 24000 * 40 ~/ 1000 * 2);
        expect(probes, greaterThan(0));
        // Each yield sleeps 12 ms instead of resuming immediately.
        expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(12));
      },
    );

    test('an empty duration renders nothing', () async {
      expect(
        await SsbBasebandSimulator(config).renderLoopPcmAsync(Duration.zero),
        isEmpty,
      );
      expect(
        SsbBasebandSimulator(config).renderLoopPcm(Duration.zero),
        isEmpty,
      );
    });
  });
}
