import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/pcm_level.dart';

const int _sampleRate = 24000;

Uint8List _tone({required int samples, required int amplitude}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(
      index * 2,
      (sin(2 * pi * 700 * index / _sampleRate) * amplitude).round(),
      Endian.little,
    );
  }
  return bytes;
}

Uint8List _filled(int samples, int value) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(index * 2, value, Endian.little);
  }
  return bytes;
}

void main() {
  group('measurePcmLevel', () {
    test('an empty clip has no level', () {
      final level = measurePcmLevel(Uint8List(0));

      expect(level.rms, 0);
      expect(level.peak, 0);
      expect(level.isSilent, isTrue);
    });

    test('a clip below the activity threshold counts as silent', () {
      // 16 LSB is ~-66 dBFS: audible on paper, but under the 0.003 threshold
      // that separates a real syllable from the noise floor of the recorder.
      final level = measurePcmLevel(_filled(240, 16));

      expect(level.peak, closeTo(16 / 32768, 1e-9));
      expect(level.rms, 0);
      expect(level.startSample, 0);
      expect(level.endSample, 0);
      expect(level.isSilent, isTrue);
      // Normalisation must hand the clip back untouched.
      expect(normalizeSpeechPcm(_filled(240, 16)).length, 240 * 2);
    });

    test('the active region starts and ends on the loud samples', () {
      const leadSamples = 4800;
      final tone = _tone(samples: 2400, amplitude: 12000);
      final padded = Uint8List(tone.length + leadSamples * 2)
        ..setRange(leadSamples * 2, leadSamples * 2 + tone.length, tone);

      final level = measurePcmLevel(padded);

      expect(level.startSample, greaterThanOrEqualTo(leadSamples));
      expect(level.endSample, lessThanOrEqualTo(leadSamples + 2400));
      expect(level.endSample, greaterThan(level.startSample));
      expect(level.rms, greaterThan(0.2));
      expect(level.isSilent, isFalse);
    });
  });

  group('pcmRmsAsync', () {
    test('an empty clip is 0 without scanning', () async {
      expect(await pcmRmsAsync(Uint8List(0)), 0);
    });

    test('matches the synchronous RMS for a clip inside one chunk', () async {
      final pcm = _tone(samples: 4800, amplitude: 9000);

      expect(await pcmRmsAsync(pcm), closeTo(pcmRms(pcm), 1e-12));
    });

    test('yields between chunks and still returns the exact RMS', () async {
      // 20000 samples span two 16384-sample chunks, so a zero budget forces a
      // yield after each one.
      final pcm = _tone(samples: 20000, amplitude: 9000);
      var yields = 0;

      final rms = await pcmRmsAsync(
        pcm,
        budget: Duration.zero,
        isAudioActive: () {
          yields++;
          return false;
        },
      );

      expect(yields, greaterThanOrEqualTo(1));
      expect(rms, closeTo(pcmRms(pcm), 1e-12));
    });

    test(
      'gives the audio callback a real gap while a voice is audible',
      () async {
        final pcm = _tone(samples: 17000, amplitude: 4000);
        final watch = Stopwatch()..start();

        final rms = await pcmRmsAsync(
          pcm,
          budget: Duration.zero,
          isAudioActive: () => true,
        );
        watch.stop();

        expect(rms, closeTo(pcmRms(pcm), 1e-12));
        // The busy path sleeps 12 ms per yield instead of yielding immediately.
        expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(12));
      },
    );
  });
}
