import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/pcm_level.dart';

const int _sampleRate = 24000;

void main() {
  test('normalisation brings a clip to the reference RMS', () {
    final input = _tone(amplitude: 3000);
    final output = normalizeSpeechPcm(input);
    expect(pcmRms(output), closeTo(referenceSpeechRms, 0.002));
  });

  test('loud and quiet clips end up at the same level', () {
    final quiet = normalizeSpeechPcm(_tone(amplitude: 2000));
    final loud = normalizeSpeechPcm(_tone(amplitude: 20000));
    expect(pcmRms(quiet), closeTo(pcmRms(loud), 0.002));
  });

  test('the peak ceiling is respected', () {
    // A very spiky clip cannot reach the RMS target without exceeding the
    // ceiling; the ceiling wins, like a real AGC.
    final spiky = _spikes(amplitude: 32000);
    final output = normalizeSpeechPcm(spiky);
    final level = measurePcmLevel(output);
    expect(level.peak, lessThanOrEqualTo(speechPeakCeiling + 1e-4));
  });

  test('active-region RMS excludes leading and trailing silence', () {
    final pcm = _withSilence(_tone(amplitude: 8000), 2400, 2400);
    final level = measurePcmLevel(pcm);
    expect(level.startSample, greaterThanOrEqualTo(2400));
    expect(level.endSample, lessThanOrEqualTo(pcm.length ~/ 2 - 2400));
    // The active region is normalised; the full clip still contains the
    // silence, so its overall RMS is naturally lower.
    final normalized = measurePcmLevel(normalizeSpeechPcm(pcm));
    expect(normalized.rms, closeTo(referenceSpeechRms, 0.005));
  });

  test('silence is returned unchanged', () {
    final silence = Uint8List(4800);
    expect(normalizeSpeechPcm(silence), silence);
  });
}

Uint8List _tone({required int amplitude, int samples = 24000}) {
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

Uint8List _spikes({required int amplitude, int samples = 24000}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index += 1200) {
    data.setInt16(index * 2, amplitude, Endian.little);
  }
  return bytes;
}

Uint8List _withSilence(Uint8List pcm, int leading, int trailing) {
  final output = Uint8List(pcm.length + (leading + trailing) * 2);
  output.setRange(leading * 2, leading * 2 + pcm.length, pcm);
  return output;
}
