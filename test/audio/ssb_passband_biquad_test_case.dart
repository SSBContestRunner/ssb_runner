import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';

const double _sampleRate = 24000;

/// Steady-state gain of a biquad at [frequencyHz], measured on a sine.
///
/// The first 0.25 s are skipped so the measurement only sees the steady state,
/// and the input amplitude stays well inside full scale so nothing clips.
double _gainAt(double Function(double) process, double frequencyHz) {
  const amplitude = 0.5;
  const total = 24000;
  const skip = 6000;
  var sumSquares = 0.0;
  for (var index = 0; index < total; index++) {
    final input = sin(2 * pi * frequencyHz * index / _sampleRate) * amplitude;
    final output = process(input);
    if (index >= skip) {
      sumSquares += output * output;
    }
  }
  final outputRms = sqrt(sumSquares / (total - skip));
  return outputRms / (amplitude / sqrt(2));
}

double _gainOf(Biquad filter, double frequencyHz) =>
    _gainAt(filter.process, frequencyHz);

/// A deterministic, filter-independent test signal.
List<double> _noiseLike(int count) {
  var state = 0x2545F491;
  return <double>[
    for (var index = 0; index < count; index++)
      () {
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF;
        return state / 0x7FFFFFFF * 2 - 1;
      }(),
  ];
}

void main() {
  group('Biquad factories', () {
    test('lowPass is flat in the passband and rejects above the cutoff', () {
      final filter = Biquad.lowPass(24000, 1000, 0.707);

      expect(_gainOf(filter, 200), closeTo(1, 0.05));
      // A second-order Butterworth sits at -3 dB on the cutoff.
      expect(_gainOf(filter, 1000), closeTo(0.707, 0.05));
      expect(_gainOf(filter, 4000), lessThan(0.1));

      final low = _gainOf(filter, 200);
      final mid = _gainOf(filter, 1000);
      final high = _gainOf(filter, 4000);
      expect(low, greaterThan(mid));
      expect(mid, greaterThan(high));
    });

    test('highPass is the mirror image of the low-pass skirt', () {
      final filter = Biquad.highPass(24000, 1000, 0.707);

      expect(_gainOf(filter, 6000), closeTo(1, 0.05));
      expect(_gainOf(filter, 1000), closeTo(0.707, 0.05));
      expect(_gainOf(filter, 100), lessThan(0.1));

      expect(_gainOf(filter, 6000), greaterThan(_gainOf(filter, 1000)));
      expect(_gainOf(filter, 1000), greaterThan(_gainOf(filter, 100)));
    });

    test('bandPass keeps unity gain at its centre and rejects both sides', () {
      final filter = Biquad.bandPass(24000, 1200, 3);

      expect(_gainOf(filter, 1200), closeTo(1, 0.1));
      expect(_gainOf(filter, 300), lessThan(0.4));
      expect(_gainOf(filter, 4500), lessThan(0.4));
    });
  });

  group('in-place retuning', () {
    /// Compares the impulse response of a retuned filter with a fresh one.
    void expectSameResponse(Biquad retuned, Biquad fresh) {
      for (var index = 0; index < 512; index++) {
        final input = index == 0 ? 1.0 : 0.0;
        expect(
          retuned.process(input),
          closeTo(fresh.process(input), 1e-12),
          reason: 'impulse response differs at sample $index',
        );
      }
    }

    test('setLowPass keeps the running state and matches a new lowPass', () {
      final retuned = Biquad.lowPass(24000, 6000, 0.707);

      // Warm the state so a reset would be visible in the next output.
      for (var index = 0; index < 64; index++) {
        retuned.process(1);
      }
      retuned.setLowPass(24000, 500, 0.707);
      expect(
        retuned.process(0).abs(),
        greaterThan(1e-6),
        reason: 'retuning must not clear the filter state',
      );

      retuned.reset();
      expectSameResponse(retuned, Biquad.lowPass(24000, 500, 0.707));
      expect(_gainOf(retuned, 500), closeTo(0.707, 0.05));
      expect(_gainOf(retuned, 6000), lessThan(0.1));
    });

    test('setHighPass keeps the running state and matches a new highPass', () {
      final retuned = Biquad.highPass(24000, 6000, 0.707);

      for (var index = 0; index < 64; index++) {
        retuned.process(1);
      }
      retuned.setHighPass(24000, 500, 0.707);
      expect(retuned.process(0).abs(), greaterThan(1e-6));

      retuned.reset();
      expectSameResponse(retuned, Biquad.highPass(24000, 500, 0.707));
      expect(_gainOf(retuned, 500), closeTo(0.707, 0.05));
      expect(_gainOf(retuned, 100), lessThan(0.1));
    });

    test('setBandPass keeps the running state and matches a new bandPass', () {
      final retuned = Biquad.bandPass(24000, 6000, 3);

      for (var index = 0; index < 64; index++) {
        retuned.process(1);
      }
      retuned.setBandPass(24000, 1200, 3);
      expect(retuned.process(0).abs(), greaterThan(1e-6));

      retuned.reset();
      expectSameResponse(retuned, Biquad.bandPass(24000, 1200, 3));
      expect(_gainOf(retuned, 1200), closeTo(1.0, 0.1));
      expect(_gainOf(retuned, 300), lessThan(0.4));
    });
  });

  group('Biquad.reset', () {
    test('clears every state tap so a silenced input silences the output', () {
      final filter = Biquad.bandPass(24000, 1000, 2);
      for (var index = 0; index < 200; index++) {
        filter.process(sin(2 * pi * 1000 * index / _sampleRate));
      }
      expect(filter.process(0).abs(), greaterThan(1e-9));

      filter.reset();
      expect(filter.process(0), 0.0);
      expect(filter.process(0), 0.0);
    });

    test('replaying the same signal after a reset is bit-identical', () {
      final filter = Biquad.highPass(24000, 400, 0.9);
      final input = _noiseLike(1024);

      final first = <double>[
        for (final sample in input) filter.process(sample),
      ];
      filter.reset();
      final second = <double>[
        for (final sample in input) filter.process(sample),
      ];

      expect(second, first);
    });
  });

  group('SsbPassbandFilter', () {
    test('passes the SSB passband at unity gain', () {
      final filter = SsbPassbandFilter();
      expect(filter.sampleRate, 24000);
      expect(_gainAt(filter.process, 1000), closeTo(1, 0.05));
    });

    test('rejects audio far outside the 300-2700 Hz passband', () {
      final filter = SsbPassbandFilter();
      expect(_gainAt(filter.process, 6000), lessThan(0.02));
      expect(_gainAt(filter.process, 60), lessThan(0.02));
    });

    test('reset produces the exact same output for the same input', () {
      final filter = SsbPassbandFilter();
      final input = _noiseLike(4096);

      final first = <double>[
        for (final sample in input) filter.process(sample),
      ];
      filter.reset();
      final second = <double>[
        for (final sample in input) filter.process(sample),
      ];

      expect(second, first);
      // A zeroed filter fed silence stays silent.
      filter.reset();
      expect(filter.process(0), 0.0);
    });
  });

  group('SsbNoiseShaper', () {
    tearDown(() {
      // The gain cache and the preset switch are process-wide.
      SsbNoiseShaper.debugClearGainCache();
      SsbNoiseShaper.debugSetPresetsEnabled(enabled: true);
    });

    test('publishes the in-band RMS of uniform white noise', () {
      final shaper = SsbNoiseShaper();

      // Uniform white on [-1, 1] has RMS 1/sqrt(3); only the 300-2700 Hz part
      // of it survives the passband.
      expect(
        shaper.inBandWhiteRms,
        closeTo(0.5773502691896258 * sqrt(2400 / 12000), 1e-12),
      );
      expect(shaper.inBandWhiteRms, closeTo(0.2582, 1e-3));
    });

    test('reset clears the shaped-noise state', () {
      final shaper = SsbNoiseShaper();
      for (var index = 0; index < 500; index++) {
        shaper.process(index.isEven ? 0.9 : -0.9);
      }
      expect(shaper.process(0).abs(), greaterThan(1e-6));

      shaper.reset();
      expect(shaper.process(0), 0.0);
      expect(shaper.process(0), 0.0);
    });
  });
}
