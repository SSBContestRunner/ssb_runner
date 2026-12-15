import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_if_design.dart';

export 'package:ssb_runner/audio/ssb_if_design.dart';

/// 8th-order Elliptic SSB IF bandpass filter (default 300–2700 Hz, 0.2 dB
/// passband ripple, 60 dB stopband attenuation).
///
/// Mirrors `scipy.signal.ellip(8, 0.2, 60.0, [lo, hi], btype="bandpass",
/// fs=fs, output="sos")` from the reference Python simulator. An even-order
/// `N = 8` elliptic prototype yields 8 conjugate pole/zero pairs after the
/// analog lowpass-to-bandpass and bilinear transforms — 8 real biquad SOS
/// sections with razor-sharp crystal/DSP transceiver skirts.
class SsbEllipticIfFilter {
  new({
    SsbIfPassband passband = const SsbIfPassband(),
    SsbIfSpec spec = const SsbIfSpec(),
  }) : passband = passband,
       spec = spec,
       sections = designEllipticBandpassSos(passband, spec: spec) {
    _z1 = Float64List(sections.length);
    _z2 = Float64List(sections.length);
  }

  new _fromSections(this.passband, this.spec, this.sections)
    : _z1 = Float64List(sections.length),
      _z2 = Float64List(sections.length);

  /// Passband the coefficients were designed for.
  final SsbIfPassband passband;

  /// Prototype shape the coefficients were designed for.
  final SsbIfSpec spec;

  /// Cascade of second-order sections, lowest Q first.
  final List<SosSection> sections;

  late final Float64List _z1;
  late final Float64List _z2;

  /// Sample rate the coefficients are valid for, in Hz.
  int get sampleRate => passband.sampleRate;

  /// Creates an independent zero-state filter sharing the exact same cached
  /// SOS coefficients.
  SsbEllipticIfFilter clone() =>
      SsbEllipticIfFilter._fromSections(passband, spec, sections);

  /// Direct-Form-II Transposed SOS cascade for one real sample.
  double process(double input) {
    var x = input;
    final count = sections.length;
    for (var i = 0; i < count; i++) {
      final section = sections[i];
      final y = section.b.b0 * x + _z1[i];
      _z1[i] = section.b.b1 * x - section.a.a1 * y + _z2[i];
      _z2[i] = section.b.b2 * x - section.a.a2 * y;
      x = y;
    }
    return x;
  }

  /// Processes [buffer] in place.
  void processInPlace(Float64List buffer, [int? length]) {
    final n = length ?? buffer.length;
    final count = sections.length;
    for (var i = 0; i < count; i++) {
      final section = sections[i];
      final b0 = section.b.b0;
      final b1 = section.b.b1;
      final b2 = section.b.b2;
      final a1 = section.a.a1;
      final a2 = section.a.a2;
      var z1 = _z1[i];
      var z2 = _z2[i];
      for (var k = 0; k < n; k++) {
        final x = buffer[k];
        final y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        buffer[k] = y;
      }
      _z1[i] = z1;
      _z2[i] = z2;
    }
  }

  /// Evaluates total magnitude response |H(f)| at [freqHz].
  double magnitudeAt(double freqHz) {
    var mag = 1.0;
    for (final section in sections) {
      mag *= section.magnitudeAt(freqHz, sampleRate);
    }
    return mag;
  }

  void reset() {
    _z1.fillRange(0, _z1.length, 0);
    _z2.fillRange(0, _z2.length, 0);
  }
}

/// Passes a 16-bit little-endian mono PCM buffer through an 8th-order elliptic
/// SSB IF bandpass filter (300–2700 Hz by default).
Uint8List applySsbIfFilterPcm(
  Uint8List pcm, {
  SsbIfPassband passband = const SsbIfPassband(),
  SsbEllipticIfFilter? filter,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0) return Uint8List(0);

  final activeFilter = filter ?? SsbEllipticIfFilter(passband: passband);
  final input = ByteData.sublistView(pcm);
  final work = Float64List(count);
  for (var i = 0; i < count; i++) {
    work[i] = input.getInt16(i * 2, Endian.little) / 32768.0;
  }
  activeFilter.processInPlace(work, count);

  final output = Uint8List(count * 2);
  final outData = ByteData.sublistView(output);
  for (var i = 0; i < count; i++) {
    final sample = (work[i] * 32767.0).round().clamp(-32768, 32767);
    outData.setInt16(i * 2, sample, Endian.little);
  }
  return output;
}
