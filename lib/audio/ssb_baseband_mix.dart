part of 'ssb_baseband_sim.dart';

const double _twoPi = 2.0 * math.pi;

/// Places an analytic voice `v = vRe + j*vIm` at an RF offset and adds the real
/// part `Re(v * exp(j*2*pi*fOff*t))` (USB) or
/// `Re(conj(v) * exp(-j*2*pi*fOff*t))` (LSB) into [dst].
void _addPlacedReal(
  Float64List dst,
  Float64List vRe,
  Float64List vIm,
  ({int fs, double offsetHz, int sampleIndex, double gain}) placement,
) {
  final n = dst.length;
  final omega = _twoPi * placement.offsetHz / placement.fs;
  final theta = (omega * placement.sampleIndex) % _twoPi;
  var cosT = math.cos(theta);
  var sinT = math.sin(theta);
  final dCos = math.cos(omega);
  final dSin = math.sin(omega);

  for (var i = 0; i < n; i++) {
    dst[i] += placement.gain * (vRe[i] * cosT - vIm[i] * sinT);
    final nextCos = cosT * dCos - sinT * dSin;
    final nextSin = sinT * dCos + cosT * dSin;
    cosT = nextCos;
    sinT = nextSin;
  }
}
