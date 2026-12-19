import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';

const int _sampleRate = 24000;

Uint8List _tone(double frequency, {int samples = 4800, int amplitude = 8000}) {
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
  test('frequency shift keeps the clip duration', () {
    final input = _tone(1000);
    final shifted = frequencyShiftPcm(input, shiftHz: 400);
    expect(shifted.length, input.length);
  });

  test('a positive offset moves the tone up', () {
    final shifted = frequencyShiftPcm(_tone(1000), shiftHz: 400);
    final data = ByteData.sublistView(shifted);
    final old = _goertzel(data, 4800, 1000 / _sampleRate);
    final moved = _goertzel(data, 4800, 1400 / _sampleRate);
    expect(moved, greaterThan(old * 4));
  });

  test('a negative offset moves the tone down', () {
    final shifted = frequencyShiftPcm(_tone(1500), shiftHz: -400);
    final data = ByteData.sublistView(shifted);
    final old = _goertzel(data, 4800, 1500 / _sampleRate);
    final moved = _goertzel(data, 4800, 1100 / _sampleRate);
    expect(moved, greaterThan(old * 4));
  });

  test('the dominant peak lands within 5 Hz of the requested shift', () {
    final shifted = frequencyShiftPcm(_tone(1000), shiftHz: 350);
    final data = ByteData.sublistView(shifted);

    var bestFrequency = 0.0;
    var bestPower = -1.0;
    for (var frequency = 1300.0; frequency <= 1400.0; frequency += 1) {
      final power = _goertzel(data, 4800, frequency / _sampleRate);
      if (power > bestPower) {
        bestPower = power;
        bestFrequency = frequency;
      }
    }
    expect(bestFrequency, closeTo(1350, 5));
  });

  test('the shifted signal is band-limited to the SSB passband', () {
    // A 2500 Hz tone shifted up by 600 Hz sits at 3100 Hz, outside the
    // receiver filter; the post-shift band limit must suppress it relative to
    // an unband-limited shift.
    final input = _tone(2500);
    final limited = frequencyShiftPcm(input, shiftHz: 600);
    final unlimited = frequencyShiftPcm(input, shiftHz: 600, bandLimit: false);
    final limitedPower = _goertzel(
      ByteData.sublistView(limited),
      4800,
      3100 / _sampleRate,
    );
    final unlimitedPower = _goertzel(
      ByteData.sublistView(unlimited),
      4800,
      3100 / _sampleRate,
    );
    expect(limitedPower, lessThan(unlimitedPower * 0.5));
  });

  test('zero offset is an exact copy', () {
    final input = _tone(1000);
    expect(frequencyShiftPcm(input, shiftHz: 0), input);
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
