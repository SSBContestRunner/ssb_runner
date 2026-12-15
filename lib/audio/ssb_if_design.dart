import 'dart:math' as math;
import 'dart:typed_data';

part 'ssb_if_prototype.dart';

/// Passband of one SSB IF filter design.
class SsbIfPassband {
  const new({
    this.sampleRate = 24000,
    this.lowHz = 300.0,
    this.highHz = 2700.0,
  });

  /// Sample rate the design is valid for, in Hz.
  final int sampleRate;

  /// Lower passband edge, in Hz.
  final double lowHz;

  /// Upper passband edge, in Hz.
  final double highHz;
}

/// Shape of the elliptic prototype behind an IF filter design.
class SsbIfSpec {
  const new({this.order = 8, this.rippleDb = 0.2, this.stopDb = 60.0});

  /// Filter order; must be a positive even integer.
  final int order;

  /// Passband ripple, in dB.
  final double rippleDb;

  /// Stopband attenuation, in dB.
  final double stopDb;
}

/// One biquad second-order section (SOS) with normalized `a0 = 1.0`.
class SosSection {
  const new({required this.b, required this.a});

  /// Numerator coefficients `b0`, `b1`, `b2`.
  final ({double b0, double b1, double b2}) b;

  /// Denominator coefficients `a1`, `a2` (with `a0 == 1.0`).
  final ({double a1, double a2}) a;

  /// Evaluates the section's complex frequency response magnitude at [freqHz].
  double magnitudeAt(double freqHz, int sampleRate) {
    final b = this.b;
    final a = this.a;
    final omega = 2 * math.pi * freqHz / sampleRate;
    final c1 = math.cos(omega);
    final s1 = math.sin(omega);
    final c2 = math.cos(2 * omega);
    final s2 = math.sin(2 * omega);
    final numRe = b.b0 + b.b1 * c1 + b.b2 * c2;
    final numIm = -(b.b1 * s1 + b.b2 * s2);
    final denRe = 1.0 + a.a1 * c1 + a.a2 * c2;
    final denIm = -(a.a1 * s1 + a.a2 * s2);
    final numMag2 = numRe * numRe + numIm * numIm;
    final denMag2 = denRe * denRe + denIm * denIm;
    if (denMag2 <= 0) return 0;
    return math.sqrt(numMag2 / denMag2);
  }
}

final Map<String, List<SosSection>> _sosCache = <String, List<SosSection>>{};

/// Designs (and caches) a digital elliptic bandpass filter as a cascade of
/// normalized second-order sections using Orfanidis's exact Landen-transform
/// elliptic prototype + analog LP-to-BP + bilinear transform.
List<SosSection> designEllipticBandpassSos(
  SsbIfPassband passband, {
  SsbIfSpec spec = const SsbIfSpec(),
}) {
  assert(
    spec.order >= 2 && spec.order.isEven,
    'order must be a positive even integer',
  );
  assert(
    passband.lowHz > 0 &&
        passband.highHz > passband.lowHz &&
        passband.highHz < passband.sampleRate / 2,
    'band edges must be ordered inside the Nyquist limit',
  );

  final key = _sosKey(passband, spec);
  final cached = _sosCache[key];
  if (cached != null) return cached;

  final sections = _designSections(passband, spec);
  _sosCache[key] = sections;
  return sections;
}

String _sosKey(SsbIfPassband passband, SsbIfSpec spec) =>
    '${passband.sampleRate}|${passband.lowHz.toStringAsFixed(3)}|'
    '${passband.highHz.toStringAsFixed(3)}|${spec.order}|'
    '${spec.rippleDb.toStringAsFixed(3)}|${spec.stopDb.toStringAsFixed(3)}';

List<SosSection> _designSections(SsbIfPassband passband, SsbIfSpec spec) {
  final proto = _ellipticAnalogPrototype(
    spec.order,
    spec.rippleDb,
    spec.stopDb,
  );
  final edges = _prewarp(passband);

  // Analog LP -> BP: s^2 - (bw * s_lp) * s + w0^2 = 0, then the bilinear
  // transform z = (1 + s) / (1 - s).
  final zBp = _toBandpassRoots(proto.zeros, edges);
  final pBp = _toBandpassRoots(proto.poles, edges);
  final gBp =
      proto.gain * math.pow(edges.bw, proto.poles.length - proto.zeros.length);
  final gd = _bilinearGain(gBp, zBp, pBp);
  final raw = _pairSections(_bilinearRoots(pBp), _bilinearRoots(zBp));
  return _normalizeSections(raw, passband, gd);
}

/// Prewarps the digital band edges for the bilinear transform.
({double bw, double w0Sq}) _prewarp(SsbIfPassband passband) {
  final w1 = math.tan(math.pi * passband.lowHz / passband.sampleRate);
  final w2 = math.tan(math.pi * passband.highHz / passband.sampleRate);
  return (bw: w2 - w1, w0Sq: w1 * w2);
}

/// Maps every analog lowpass root onto its two bandpass roots.
List<_Complex> _toBandpassRoots(
  List<_Complex> roots,
  ({double bw, double w0Sq}) edges,
) {
  final mapped = <_Complex>[];
  for (final root in roots) {
    final b = root * (-edges.bw);
    final disc = (b * b - _Complex(4.0 * edges.w0Sq, 0)).sqrt();
    mapped
      ..add(((-b) + disc) * 0.5)
      ..add(((-b) - disc) * 0.5);
  }
  return mapped;
}

List<_Complex> _bilinearRoots(List<_Complex> roots) => <_Complex>[
  for (final root in roots) (_Complex.one + root) / (_Complex.one - root),
];

_Complex _productOneMinus(List<_Complex> roots) {
  var product = _Complex.one;
  for (final root in roots) {
    product = product * (_Complex.one - root);
  }
  return product;
}

double _bilinearGain(double gBp, List<_Complex> zBp, List<_Complex> pBp) {
  final numerator = _productOneMinus(zBp).abs();
  final denominator = _productOneMinus(pBp).abs();
  return gBp * (numerator / denominator);
}

/// Pairs conjugate poles (highest Q first for optimal pairing) with nearest
/// conjugate zeros, then sorts sections ascending by pole radius (lowest Q
/// first) for optimal numerical stability in DF-II Transposed.
List<SosSection> _pairSections(List<_Complex> pd, List<_Complex> zd) {
  final pPos = <_Complex>[
    for (final p in pd)
      if (p.im >= 0) p,
  ]..sort((a, b) => b.abs().compareTo(a.abs()));
  final zPos = <_Complex>[
    for (final z in zd)
      if (z.im >= 0) z,
  ];

  final used = List<bool>.filled(zPos.length, false);
  final raw = <SosSection>[];
  for (final p in pPos) {
    final index = _nearestZero(p, zPos, used);
    used[index] = true;
    final z = zPos[index];
    raw.add(
      SosSection(
        b: (b0: 1, b1: -2.0 * z.re, b2: z.abs2()),
        a: (a1: -2.0 * p.re, a2: p.abs2()),
      ),
    );
  }

  // Sort lowest-Q (smallest a2 = |p|^2) first, highest-Q last.
  raw.sort((a, b) => a.a.a2.compareTo(b.a.a2));
  return raw;
}

int _nearestZero(_Complex pole, List<_Complex> zeros, List<bool> used) {
  var bestIndex = -1;
  var bestDistance = double.infinity;
  for (var j = 0; j < zeros.length; j++) {
    if (used[j]) continue;
    final distance = (pole - zeros[j]).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      bestIndex = j;
    }
  }
  return bestIndex;
}

/// Distributes the overall gain so every section has ~unity gain at the
/// geometric passband center, preventing internal state overflow/underflow.
List<SosSection> _normalizeSections(
  List<SosSection> raw,
  SsbIfPassband passband,
  double gd,
) {
  final centerHz = math.sqrt(passband.lowHz * passband.highHz);
  var prodCenter = 1.0;
  final centerGains = Float64List(raw.length);
  for (var i = 0; i < raw.length; i++) {
    final gain = raw[i].magnitudeAt(centerHz, passband.sampleRate);
    centerGains[i] = gain;
    prodCenter *= gain;
  }
  final targetPerSection = math
      .pow(gd * prodCenter, 1.0 / raw.length)
      .toDouble();

  return List<SosSection>.unmodifiable(<SosSection>[
    for (var i = 0; i < raw.length; i++)
      _scaledSection(raw[i], targetPerSection / centerGains[i]),
  ]);
}

SosSection _scaledSection(SosSection section, double scale) => SosSection(
  b: (
    b0: section.b.b0 * scale,
    b1: section.b.b1 * scale,
    b2: section.b.b2 * scale,
  ),
  a: section.a,
);
