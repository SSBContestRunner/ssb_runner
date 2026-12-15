part of 'ssb_if_design.dart';

/// Analog elliptic lowpass prototype (poles, zeros and DC gain).
class _AnalogPrototype {
  const new({required this.zeros, required this.poles, required this.gain});

  final List<_Complex> zeros;
  final List<_Complex> poles;
  final double gain;
}

/// Orfanidis exact elliptic prototype for an even order `n`.
_AnalogPrototype _ellipticAnalogPrototype(int n, double rpDb, double rsDb) {
  final ep = math.sqrt(math.pow(10.0, rpDb / 10.0).toDouble() - 1.0);
  final es = math.sqrt(math.pow(10.0, rsDb / 10.0).toDouble() - 1.0);
  final k1 = ep / es;
  final k1p = math.sqrt(1.0 - k1 * k1);
  final k = _ellipticSelectivity(k1p, n);
  final v0 = _ellipticPoleAngle(k1, ep) / n;
  final (zeros, poles) = _ellipticRoots(n, k, v0);
  return _AnalogPrototype(
    zeros: zeros,
    poles: poles,
    gain: _prototypeGain(ep, zeros, poles),
  );
}

/// Selectivity factor `k` of the elliptic rational function.
double _ellipticSelectivity(double k1p, int n) {
  final l = n ~/ 2;
  var prod = 1.0;
  for (var i = 1; i <= l; i++) {
    final ui = (2.0 * i - 1.0) / n;
    final s = _sne(_Complex(ui, 0), k1p).re;
    prod *= s * s * s * s;
  }
  final kp = math.pow(k1p, n).toDouble() * prod;
  return math.sqrt(1.0 - kp * kp);
}

/// Newton solve of `Im(sn(j * u * K(k1), k1)) = 1 / ep` for the pole angle.
double _ellipticPoleAngle(double k1, double ep) {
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
  return u;
}

/// Zero and pole pairs of the prototype, in ascending index order.
(List<_Complex>, List<_Complex>) _ellipticRoots(int n, double k, double v0) {
  final l = n ~/ 2;
  final zeros = <_Complex>[];
  final poles = <_Complex>[];
  for (var i = 1; i <= l; i++) {
    final ui = (2.0 * i - 1.0) / n;
    final zetaI = _cde(_Complex(ui, 0), k).re;
    _appendConjugatePair(zeros, _Complex(0, 1.0 / (k * zetaI)));

    final cdVal = _cde(_Complex(ui, -v0), k);
    _appendConjugatePair(poles, _Complex(-cdVal.im, cdVal.re)); // j * cdVal
  }
  return (zeros, poles);
}

void _appendConjugatePair(List<_Complex> roots, _Complex root) {
  roots
    ..add(root)
    ..add(root.conj());
}

/// DC gain of the prototype, normalized for `|H(0)| = 1 / sqrt(1 + ep^2)`.
double _prototypeGain(double ep, List<_Complex> zeros, List<_Complex> poles) {
  final h0 = 1.0 / math.sqrt(1.0 + ep * ep);
  var poleProd = _Complex.one;
  for (final p in poles) {
    poleProd = poleProd * (-p);
  }
  var zeroProd = _Complex.one;
  for (final z in zeros) {
    zeroProd = zeroProd * (-z);
  }
  return h0 * (poleProd.abs() / zeroProd.abs());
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
