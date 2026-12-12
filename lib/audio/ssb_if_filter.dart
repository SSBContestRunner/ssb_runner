import 'dart:math' as math;
import 'dart:typed_data';

/// One biquad second-order section (SOS) with normalized `a0 = 1.0`.
class SosSection {
  const new({
    required this.b0,
    required this.b1,
    required this.b2,
    required this.a1,
    required this.a2,
  });

  final double b0;
  final double b1;
  final double b2;
  final double a1;
  final double a2;

  /// Evaluates the section's complex frequency response magnitude at [freqHz].
  double magnitudeAt(double freqHz, int sampleRate) {
    final omega = 2 * math.pi * freqHz / sampleRate;
    final c1 = math.cos(omega);
    final s1 = math.sin(omega);
    final c2 = math.cos(2 * omega);
    final s2 = math.sin(2 * omega);
    final numRe = b0 + b1 * c1 + b2 * c2;
    final numIm = -(b1 * s1 + b2 * s2);
    final denRe = 1.0 + a1 * c1 + a2 * c2;
    final denIm = -(a1 * s1 + a2 * s2);
    final numMag2 = numRe * numRe + numIm * numIm;
    final denMag2 = denRe * denRe + denIm * denIm;
    if (denMag2 <= 0) return 0;
    return math.sqrt(numMag2 / denMag2);
  }
}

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
    this.sampleRate = 24000,
    this.lowHz = 300.0,
    this.highHz = 2700.0,
    this.order = 8,
    this.rippleDb = 0.2,
    this.stopDb = 60.0,
  }) : sections = designEllipticBandpassSos(
         sampleRate: sampleRate,
         lowHz: lowHz,
         highHz: highHz,
         order: order,
         rippleDb: rippleDb,
         stopDb: stopDb,
       ) {
    _z1 = Float64List(sections.length);
    _z2 = Float64List(sections.length);
  }

  new _fromSections({
    required this.sampleRate,
    required this.lowHz,
    required this.highHz,
    required this.order,
    required this.rippleDb,
    required this.stopDb,
    required this.sections,
  }) : _z1 = Float64List(sections.length),
       _z2 = Float64List(sections.length);

  final int sampleRate;
  final double lowHz;
  final double highHz;
  final int order;
  final double rippleDb;
  final double stopDb;
  final List<SosSection> sections;

  late final Float64List _z1;
  late final Float64List _z2;

  /// Creates an independent zero-state filter sharing the exact same cached
  /// SOS coefficients.
  SsbEllipticIfFilter clone() => SsbEllipticIfFilter._fromSections(
    sampleRate: sampleRate,
    lowHz: lowHz,
    highHz: highHz,
    order: order,
    rippleDb: rippleDb,
    stopDb: stopDb,
    sections: sections,
  );

  /// Direct-Form-II Transposed SOS cascade for one real sample.
  double process(double input) {
    var x = input;
    final count = sections.length;
    for (var i = 0; i < count; i++) {
      final s = sections[i];
      final y = s.b0 * x + _z1[i];
      _z1[i] = s.b1 * x - s.a1 * y + _z2[i];
      _z2[i] = s.b2 * x - s.a2 * y;
      x = y;
    }
    return x;
  }

  /// Processes [buffer] in place.
  void processInPlace(Float64List buffer, [int? length]) {
    final n = length ?? buffer.length;
    final count = sections.length;
    for (var i = 0; i < count; i++) {
      final s = sections[i];
      final b0 = s.b0;
      final b1 = s.b1;
      final b2 = s.b2;
      final a1 = s.a1;
      final a2 = s.a2;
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
    for (final s in sections) {
      mag *= s.magnitudeAt(freqHz, sampleRate);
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
  int sampleRate = 24000,
  double lowHz = 300.0,
  double highHz = 2700.0,
  SsbEllipticIfFilter? filter,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0) return Uint8List(0);

  final activeFilter =
      filter ??
      SsbEllipticIfFilter(sampleRate: sampleRate, lowHz: lowHz, highHz: highHz);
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

final Map<String, List<SosSection>> _sosCache = <String, List<SosSection>>{};

/// Designs (and caches) a digital elliptic bandpass filter as a cascade of
/// normalized second-order sections using Orfanidis's exact Landen-transform
/// elliptic prototype + analog LP-to-BP + bilinear transform.
List<SosSection> designEllipticBandpassSos({
  required int sampleRate,
  required double lowHz,
  required double highHz,
  int order = 8,
  double rippleDb = 0.2,
  double stopDb = 60.0,
}) {
  assert(order >= 2 && order.isEven, 'order must be a positive even integer');
  assert(
    lowHz > 0 && highHz > lowHz && highHz < sampleRate / 2,
    'band edges must be ordered inside the Nyquist limit',
  );

  final key =
      '$sampleRate|${lowHz.toStringAsFixed(3)}|${highHz.toStringAsFixed(3)}|$order|${rippleDb.toStringAsFixed(3)}|${stopDb.toStringAsFixed(3)}';
  final cached = _sosCache[key];
  if (cached != null) return cached;

  final proto = _ellipticAnalogPrototype(order, rippleDb, stopDb);

  // Prewarp digital band edges for bilinear transform s = (z - 1) / (z + 1).
  final w1 = math.tan(math.pi * lowHz / sampleRate);
  final w2 = math.tan(math.pi * highHz / sampleRate);
  final bw = w2 - w1;
  final w0Sq = w1 * w2;

  // Analog LP -> BP: s^2 - (bw * s_lp) * s + w0^2 = 0.
  final zBp = <_Complex>[];
  for (final z in proto.zeros) {
    final b = z * (-bw);
    final disc = (b * b - _Complex(4.0 * w0Sq, 0)).sqrt();
    zBp
      ..add(((-b) + disc) * 0.5)
      ..add(((-b) - disc) * 0.5);
  }
  final pBp = <_Complex>[];
  for (final p in proto.poles) {
    final b = p * (-bw);
    final disc = (b * b - _Complex(4.0 * w0Sq, 0)).sqrt();
    pBp
      ..add(((-b) + disc) * 0.5)
      ..add(((-b) - disc) * 0.5);
  }
  final gBp =
      proto.gain * math.pow(bw, proto.poles.length - proto.zeros.length);

  // Bilinear transform: z = (1 + s) / (1 - s).
  final zd = <_Complex>[
    for (final s in zBp) (_Complex.one + s) / (_Complex.one - s),
  ];
  final pd = <_Complex>[
    for (final s in pBp) (_Complex.one + s) / (_Complex.one - s),
  ];

  var numProd = _Complex.one;
  for (final s in zBp) {
    numProd = numProd * (_Complex.one - s);
  }
  var denProd = _Complex.one;
  for (final s in pBp) {
    denProd = denProd * (_Complex.one - s);
  }
  final gd = gBp * (numProd.abs() / denProd.abs());

  // Pair conjugate poles (highest Q first for optimal pairing) with nearest
  // conjugate zeros, then sort sections ascending by pole radius (lowest Q
  // first) for optimal numerical stability in DF-II Transposed.
  final pPos = <_Complex>[
    for (final p in pd)
      if (p.im >= 0) p,
  ]..sort((a, b) => b.abs().compareTo(a.abs()));
  final zPos = <_Complex>[
    for (final z in zd)
      if (z.im >= 0) z,
  ];

  final used = List<bool>.filled(zPos.length, false);
  final rawSections = <SosSection>[];
  for (final p in pPos) {
    var bestIdx = -1;
    var bestDist = double.infinity;
    for (var j = 0; j < zPos.length; j++) {
      if (used[j]) continue;
      final dist = (p - zPos[j]).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = j;
      }
    }
    used[bestIdx] = true;
    final z = zPos[bestIdx];
    rawSections.add(
      SosSection(
        b0: 1,
        b1: -2.0 * z.re,
        b2: z.abs2(),
        a1: -2.0 * p.re,
        a2: p.abs2(),
      ),
    );
  }

  // Sort lowest-Q (smallest a2 = |p|^2) first, highest-Q last.
  rawSections.sort((a, b) => a.a2.compareTo(b.a2));

  // Distribute overall gain so every section has ~unity gain at the geometric
  // passband center frequency, preventing internal state overflow/underflow.
  final centerHz = math.sqrt(lowHz * highHz);
  var prodCenter = 1.0;
  final centerGains = Float64List(rawSections.length);
  for (var i = 0; i < rawSections.length; i++) {
    final g = rawSections[i].magnitudeAt(centerHz, sampleRate);
    centerGains[i] = g;
    prodCenter *= g;
  }
  final targetPerSection = math
      .pow(gd * prodCenter, 1.0 / rawSections.length)
      .toDouble();

  final sections = List<SosSection>.unmodifiable(<SosSection>[
    for (var i = 0; i < rawSections.length; i++)
      SosSection(
        b0: rawSections[i].b0 * (targetPerSection / centerGains[i]),
        b1: rawSections[i].b1 * (targetPerSection / centerGains[i]),
        b2: rawSections[i].b2 * (targetPerSection / centerGains[i]),
        a1: rawSections[i].a1,
        a2: rawSections[i].a2,
      ),
  ]);

  _sosCache[key] = sections;
  return sections;
}

class _AnalogPrototype {
  const new({required this.zeros, required this.poles, required this.gain});

  final List<_Complex> zeros;
  final List<_Complex> poles;
  final double gain;
}

List<double> _landenSequence(double k) {
  final seq = <double>[k];
  var cur = k;
  while (cur > 1e-15) {
    final kp = math.sqrt(math.max(0.0, 1.0 - cur * cur));
    cur = (1.0 - kp) / (1.0 + kp);
    seq.add(cur);
  }
  return seq;
}

_Complex _cde(_Complex u, double k) {
  final v = _landenSequence(k);
  var w = (u * (math.pi / 2.0)).cos();
  for (var i = v.length - 1; i >= 1; i--) {
    final ki = v[i];
    w = _Complex(1.0 + ki, 0) / ((_Complex.one / w) + (w * ki));
  }
  return w;
}

_Complex _sne(_Complex u, double k) {
  final v = _landenSequence(k);
  var w = (u * (math.pi / 2.0)).sin();
  for (var i = v.length - 1; i >= 1; i--) {
    final ki = v[i];
    w = _Complex(1.0 + ki, 0) / ((_Complex.one / w) + (w * ki));
  }
  return w;
}

_AnalogPrototype _ellipticAnalogPrototype(int n, double rpDb, double rsDb) {
  final ep = math.sqrt(math.pow(10.0, rpDb / 10.0).toDouble() - 1.0);
  final es = math.sqrt(math.pow(10.0, rsDb / 10.0).toDouble() - 1.0);
  final k1 = ep / es;
  final k1p = math.sqrt(1.0 - k1 * k1);

  final l = n ~/ 2;
  var prod = 1.0;
  for (var i = 1; i <= l; i++) {
    final ui = (2.0 * i - 1.0) / n;
    final s = _sne(_Complex(ui, 0), k1p).re;
    prod *= s * s * s * s;
  }
  final kp = math.pow(k1p, n).toDouble() * prod;
  final k = math.sqrt(1.0 - kp * kp);

  // Newton solve: Im(sn(j * u * K(k1), k1)) = 1 / ep.
  var u = 0.5;
  final target = 1.0 / ep;
  for (var iter = 0; iter < 30; iter++) {
    final val = _sne(_Complex(0, u), k1).im;
    const du = 1e-7;
    final dval = (_sne(_Complex(0, u + du), k1).im - val) / du;
    final step = (val - target) / dval;
    u -= step;
    if (step.abs() < 1e-13) break;
  }
  final v0 = u / n;

  final zeros = <_Complex>[];
  final poles = <_Complex>[];
  for (var i = 1; i <= l; i++) {
    final ui = (2.0 * i - 1.0) / n;
    final zetaI = _cde(_Complex(ui, 0), k).re;
    final z = _Complex(0, 1.0 / (k * zetaI));
    zeros
      ..add(z)
      ..add(z.conj());

    final cdVal = _cde(_Complex(ui, -v0), k);
    final p = _Complex(-cdVal.im, cdVal.re); // j * cdVal
    poles
      ..add(p)
      ..add(p.conj());
  }

  final h0 = 1.0 / math.sqrt(1.0 + ep * ep);
  var poleProd = _Complex.one;
  for (final p in poles) {
    poleProd = poleProd * (-p);
  }
  var zeroProd = _Complex.one;
  for (final z in zeros) {
    zeroProd = zeroProd * (-z);
  }
  final gain = h0 * (poleProd.abs() / zeroProd.abs());
  return _AnalogPrototype(zeros: zeros, poles: poles, gain: gain);
}

class _Complex {
  const new(this.re, this.im);

  static const _Complex one = _Complex(1, 0);

  final double re;
  final double im;

  double abs2() => re * re + im * im;
  double abs() => math.sqrt(abs2());
  _Complex conj() => _Complex(re, -im);
  _Complex operator -() => _Complex(-re, -im);
  _Complex operator +(_Complex o) => _Complex(re + o.re, im + o.im);
  _Complex operator -(_Complex o) => _Complex(re - o.re, im - o.im);

  _Complex operator *(Object o) {
    if (o is double) return _Complex(re * o, im * o);
    final c = o as _Complex;
    return _Complex(re * c.re - im * c.im, re * c.im + im * c.re);
  }

  _Complex operator /(_Complex o) {
    final d = o.abs2();
    return _Complex((re * o.re + im * o.im) / d, (im * o.re - re * o.im) / d);
  }

  _Complex sqrt() {
    final r = abs();
    final x = math.sqrt(math.max(0.0, (r + re) * 0.5));
    final y = math.sqrt(math.max(0.0, (r - re) * 0.5));
    return _Complex(x, im < 0 ? -y : y);
  }

  _Complex sin() {
    final sinhY = (math.exp(im) - math.exp(-im)) * 0.5;
    final coshY = (math.exp(im) + math.exp(-im)) * 0.5;
    return _Complex(math.sin(re) * coshY, math.cos(re) * sinhY);
  }

  _Complex cos() {
    final sinhY = (math.exp(im) - math.exp(-im)) * 0.5;
    final coshY = (math.exp(im) + math.exp(-im)) * 0.5;
    return _Complex(math.cos(re) * coshY, -math.sin(re) * sinhY);
  }
}
