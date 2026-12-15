import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_passband.dart';

/// Windowed ideal Hilbert transformer length (odd taps, linear phase).
const int _hilbertTaps = 63;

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
  bool bandLimit = true,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0 || shiftHz == 0) {
    return Uint8List.fromList(pcm);
  }

  final samples = _decodePcm16(pcm);
  final plan = _ShiftPlan(
    coefficients: _hilbertCoefficients(_hilbertTaps),
    delay: (_hilbertTaps - 1) ~/ 2,
    omega: 2 * pi * shiftHz / sampleRate,
    filter: bandLimit ? SsbPassbandFilter(sampleRate: sampleRate) : null,
  );
  return _encodePcm16(_mixShifted(samples, plan));
}

/// Everything one shift needs besides the samples themselves.
class _ShiftPlan {
  const new({
    required this.coefficients,
    required this.delay,
    required this.omega,
    required this.filter,
  });

  final Float64List coefficients;
  final int delay;
  final double omega;
  final SsbPassbandFilter? filter;
}

Float64List _mixShifted(Float64List samples, _ShiftPlan plan) {
  final count = samples.length;
  final coefficients = plan.coefficients;
  final taps = coefficients.length;
  final shifted = Float64List(count);
  for (var index = 0; index < count; index++) {
    var imaginary = 0.0;
    for (var tap = 0; tap < taps; tap++) {
      final source = index - tap;
      if (source < 0) continue;
      imaginary += coefficients[tap] * samples[source];
    }
    final real = index >= plan.delay ? samples[index - plan.delay] : 0.0;
    final mixed =
        real * cos(plan.omega * index) - imaginary * sin(plan.omega * index);
    shifted[index] = plan.filter?.process(mixed) ?? mixed;
  }
  return shifted;
}

Float64List _decodePcm16(Uint8List pcm) {
  final count = pcm.length ~/ 2;
  final input = ByteData.sublistView(pcm);
  final samples = Float64List(count);
  for (var index = 0; index < count; index++) {
    samples[index] = input.getInt16(index * 2, Endian.little) / 32768.0;
  }
  return samples;
}

Uint8List _encodePcm16(Float64List samples) {
  final output = Uint8List(samples.length * 2);
  final data = ByteData.sublistView(output);
  for (var index = 0; index < samples.length; index++) {
    final value = (samples[index] * 32767).round().clamp(-32768, 32767);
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
