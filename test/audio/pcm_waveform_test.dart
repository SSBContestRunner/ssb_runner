import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/pcm_waveform.dart';

void main() {
  test('an empty buffer has no peaks and no duration', () {
    final waveform = PcmWaveform.fromPcm(Uint8List(0));

    expect(waveform.peaks, isEmpty);
    expect(waveform.duration, Duration.zero);
    expect(waveform.totalSamples, 0);
    expect(waveform.bytesPerSample, 2);
  });

  test('a zero bar count also produces an empty waveform', () {
    final waveform = PcmWaveform.fromPcm(Uint8List(8), bars: 0);

    expect(waveform.peaks, isEmpty);
    expect(waveform.totalSamples, 0);
  });

  test('a zero byte width falls back to 16-bit samples', () {
    final waveform = PcmWaveform.fromPcm(Uint8List(8), bytesPerSample: 0);

    expect(waveform.bytesPerSample, 2);
    expect(waveform.totalSamples, 4);
  });

  test('peaks and duration come from the sample count', () {
    final pcm = Uint8List(16);
    final waveform = PcmWaveform.fromPcm(pcm, bars: 4, sampleRate: 8000);

    expect(waveform.peaks, hasLength(4));
    expect(waveform.totalSamples, 8);
    expect(waveform.duration, const Duration(microseconds: 1000));
    expect(waveform.sampleRate, 8000);
  });

  test('the loudest sample of a bar becomes its peak', () {
    final pcm = Uint8List.fromList(<int>[
      0x00, 0x00, // 0
      0xFF, 0x7F, // 32767
      0x00, 0x80, // -32768
      0x00, 0x00, // 0
    ]);

    final waveform = PcmWaveform.fromPcm(pcm, bars: 2);

    expect(waveform.peaks[0], closeTo(32767 / 32768, 1e-6));
    expect(waveform.peaks[1], closeTo(1, 1e-9));
  });

  test('8-bit samples are centred on 128', () {
    final waveform = PcmWaveform.fromPcm(
      Uint8List.fromList(<int>[128, 255]),
      bars: 1,
      bytesPerSample: 1,
    );

    expect(waveform.peaks.single, closeTo(127 / 32768, 1e-9));
  });

  group('progressAt', () {
    test('an empty waveform has no progress', () {
      expect(PcmWaveform.fromPcm(Uint8List(0)).progressAt(Duration.zero), 0);
    });

    test('progress is clamped to the clip', () {
      final waveform = PcmWaveform.fromPcm(
        Uint8List(16),
        bars: 2,
        sampleRate: 8000,
      );

      expect(waveform.progressAt(Duration.zero), 0);
      expect(
        waveform.progressAt(const Duration(microseconds: 500)),
        closeTo(0.5, 1e-9),
      );
      expect(waveform.progressAt(const Duration(seconds: 5)), 1);
    });
  });
}
