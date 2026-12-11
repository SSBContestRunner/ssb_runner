import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_passband.dart';

/// Moves a 16-bit mono PCM clip up or down in frequency without changing its
/// duration or pitch contour.
///
/// A simple resample would change both the length and the pitch, which is not
/// what an SSB receiver does when two stations sit a few hundred hertz apart.
/// Instead this builds the analytic signal with a windowed Hilbert FIR and
/// applies a complex exponential:
///
/// ```text
/// y(t) = x(t)*cos(2*pi*delta*t) - x_hat(t)*sin(2*pi*delta*t)
/// ```
///
/// The result is band-limited to the 300–2700 Hz SSB passband afterwards so a
/// shifted voice cannot leak outside the receiver filter.
Uint8List frequencyShiftPcm(
  Uint8List pcm, {
  required double shiftHz,
  int sampleRate = 24000,
  int taps = 63,
  bool bandLimit = true,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0 || shiftHz == 0) {
    return Uint8List.fromList(pcm);
  }

  final input = ByteData.sublistView(pcm);
  final samples = Float64List(count);
  for (var index = 0; index < count; index++) {
    samples[index] = input.getInt16(index * 2, Endian.little) / 32768.0;
  }

  final effectiveTaps = taps.isOdd ? taps : taps + 1;
  final coefficients = _hilbertCoefficients(effectiveTaps);
  final delay = (effectiveTaps - 1) ~/ 2;
  final omega = 2 * pi * shiftHz / sampleRate;
  final shifted = Float64List(count);
  final filter = bandLimit ? SsbPassbandFilter(sampleRate: sampleRate) : null;

  for (var index = 0; index < count; index++) {
    var imaginary = 0.0;
    for (var tap = 0; tap < effectiveTaps; tap++) {
      final source = index - tap;
      if (source < 0) continue;
      imaginary += coefficients[tap] * samples[source];
    }
    final real = index >= delay ? samples[index - delay] : 0.0;
    final mixed = real * cos(omega * index) - imaginary * sin(omega * index);
    shifted[index] = filter == null ? mixed : filter.process(mixed);
  }

  final output = Uint8List(count * 2);
  final data = ByteData.sublistView(output);
  for (var index = 0; index < count; index++) {
    final value = (shifted[index] * 32767).round().clamp(-32768, 32767);
    data.setInt16(index * 2, value, Endian.little);
  }
  return output;
}

/// Windowed ideal Hilbert transformer.
///
/// The odd-length, odd-tap structure gives a linear-phase 90° shifter; the
/// Hamming window tames the ripple of the truncated ideal response.
Float64List _hilbertCoefficients(int taps) {
  final length = taps.isOdd ? taps : taps + 1;
  final center = (length - 1) ~/ 2;
  final coefficients = Float64List(length);
  for (var index = 0; index < length; index++) {
    final offset = index - center;
    if (offset == 0 || offset.isEven) {
      continue;
    }
    final window = 0.54 - 0.46 * cos(2 * pi * index / (length - 1));
    coefficients[index] = 2 / (pi * offset) * window;
  }
  return coefficients;
}
