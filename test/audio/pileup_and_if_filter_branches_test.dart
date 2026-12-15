import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/mix_pileup.dart';
import 'package:ssb_runner/audio/ssb_if_filter.dart';

const int _sampleRate = 24000;

Uint8List _tone({required int samples, double frequency = 1000}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(
      index * 2,
      (sin(2 * pi * frequency * index / _sampleRate) * 8000).round(),
      Endian.little,
    );
  }
  return bytes;
}

void main() {
  group('mixPileup target speech rate', () {
    test('a faster target is resampled before the mix', () {
      final target = _tone(samples: 3000);
      final interferer = PileupInterferer(pcm: _tone(samples: 600), gain: 0.3);

      final unchanged = mixPileup(target, [interferer]);
      final faster = mixPileup(target, [
        interferer,
      ], options: const PileupMixOptions(targetSpeechRate: 1.5));

      expect(unchanged.length ~/ 2, 3000);
      // 3000 samples at 1.5x become 2000, which is now the longer channel.
      expect(faster.length ~/ 2, 2000);
      expect(faster.length, lessThan(unchanged.length));
    });

    test('a rate at or below 1 leaves the target unstretched', () {
      final target = _tone(samples: 2000);
      final interferer = PileupInterferer(pcm: _tone(samples: 100));

      // The resampler is a speed-up only: slowing a station down would need
      // interpolation beyond the clip length, so it stays untouched.
      final slower = mixPileup(target, [
        interferer,
      ], options: const PileupMixOptions(targetSpeechRate: 0.8));

      expect(slower.length ~/ 2, 2000);
    });
  });

  group('SsbEllipticIfFilter.processInPlace', () {
    test('processes the whole buffer when no length is given', () {
      final input = _tone(samples: 480);
      final impulse = Float64List(480);
      final data = ByteData.sublistView(input);
      for (var index = 0; index < impulse.length; index++) {
        impulse[index] = data.getInt16(index * 2, Endian.little) / 32768.0;
      }

      final whole = Float64List.fromList(impulse);
      final explicit = Float64List.fromList(impulse);
      SsbEllipticIfFilter().processInPlace(whole);
      SsbEllipticIfFilter().processInPlace(explicit, explicit.length);

      expect(whole, explicit);
      // The filter really ran: the output differs from the input.
      expect(whole, isNot(impulse));
    });

    test('an explicit shorter length only filters that prefix', () {
      final buffer = Float64List(64);
      for (var index = 0; index < 16; index++) {
        buffer[index] = 0.5;
      }
      final tail = Float64List.fromList(buffer.sublist(20));

      SsbEllipticIfFilter().processInPlace(buffer, 20);

      expect(buffer.sublist(20), tail);
      expect(buffer[10], isNot(0.5));
    });
  });
}
