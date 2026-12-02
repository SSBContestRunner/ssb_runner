import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/mix_pileup.dart';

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
        offsetSamples: 240,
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
      offsetSamples: 0,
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
      offsetSamples: 0,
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
      offsetSamples: 4,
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
      offsetSamples: 0,
    );
    final high = PileupInterferer(
      pcm: _tone(samples: 4800, amplitude: 6000, frequency: 1800),
      gain: 0.7,
      offsetSamples: 0,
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
      frequencyOffsetHz: 400,
      gain: 1,
      offsetSamples: 0,
    );

    final mixed = mixPileup(target, [interferer]);
    final data = ByteData.sublistView(mixed);

    final oldPower = _goertzel(data, 4800, 1000 / _sampleRate);
    final newPower = _goertzel(data, 4800, 1400 / _sampleRate);
    expect(newPower, greaterThan(oldPower * 4));
  });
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
