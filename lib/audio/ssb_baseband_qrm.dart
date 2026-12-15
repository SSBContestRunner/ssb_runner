part of 'ssb_baseband_sim.dart';

// ---------------------------------------------------------------------------
// QRM: Morse CW (4 ms raised-exponential keying edges)
// ---------------------------------------------------------------------------

class _CwQrmSource {
  new({required this.fs, required this.rng, required this.cw})
    : _dit = 1.2 / cw.wpm,
      _edgeDecay = math.exp(-1.0 / (0.004 * fs)),
      _phase0 = rng.nextDouble() * _twoPi {
    if (!cw.intermittent) return;
    _burstActive = rng.nextDouble() < 0.5;
    _burstLeft = _burstActive ? rng.uniform(1.8, 4.2) : rng.uniform(1.5, 4.5);
  }

  final int fs;
  final _GaussianRng rng;
  final SsbCwQrmConfig cw;

  final double _dit;
  final double _edgeDecay;
  final double _phase0;

  double _env = 0;
  double _timer = 0;
  bool _on = false;
  double _amp = 1;

  bool _burstActive = true;
  double _burstLeft = 1000000000;

  static const List<int> _markChoices = <int>[1, 3];
  static const List<int> _gapChoices = <int>[1, 3, 7];

  void addRealTo(Float64List dst, int n, int t0, double amp) {
    final dt = n / fs;
    _advanceBurst(dt);
    _advanceCadence(dt);

    final target = (_burstActive && _on) ? _amp : 0.0;
    var env = _env;
    final k = _edgeDecay;
    final omega = _twoPi * cw.freqHz / fs;
    var cosT = math.cos(omega * t0 + _phase0);
    var sinT = math.sin(omega * t0 + _phase0);
    final dCos = math.cos(omega);
    final dSin = math.sin(omega);

    for (var i = 0; i < n; i++) {
      env = target + (env - target) * k;
      dst[i] += amp * env * cosT;
      final nextCos = cosT * dCos - sinT * dSin;
      final nextSin = sinT * dCos + cosT * dSin;
      cosT = nextCos;
      sinT = nextSin;
    }
    _env = env;
  }

  void _advanceBurst(double dt) {
    if (!cw.intermittent) return;
    _burstLeft -= dt;
    if (_burstLeft > 0) return;
    _burstActive = !_burstActive;
    _burstLeft = _burstActive ? rng.uniform(2, 5) : rng.uniform(2.5, 6.5);
    if (_burstActive) return;
    _on = false;
    _timer = 0.0;
  }

  void _advanceCadence(double dt) {
    if (!_burstActive) return;
    if (_timer <= 0.0) {
      _beginElement();
    }
    _timer -= dt;
  }

  void _beginElement() {
    _on = !_on;
    if (!_on) {
      _timer = _dit * _gapChoices[rng.nextInt(_gapChoices.length)];
      return;
    }
    _amp = rng.uniform(0.55, 1);
    _timer = _dit * _markChoices[rng.nextInt(_markChoices.length)];
  }
}

// ---------------------------------------------------------------------------
// QRM: RTTY (45.45 baud continuous-phase 2-FSK)
// ---------------------------------------------------------------------------

class _RttyQrmSource {
  new({required this.fs, required this.rng, required this.rtty})
    : _sps = fs / _baud,
      _freq = rtty.markHz,
      _edgeDecay = math.exp(-1.0 / (0.012 * fs)) {
    if (!rtty.intermittent) return;
    _burstActive = rng.nextDouble() < 0.45;
    _burstLeft = _burstActive ? rng.uniform(1.5, 3.5) : rng.uniform(2, 5.5);
  }

  static const double _baud = 45.45;

  final int fs;
  final _GaussianRng rng;
  final SsbRttyQrmConfig rtty;

  final double _sps;
  final double _edgeDecay;

  double _left = 0;
  double _freq;
  double _phase = 0;
  double _env = 0;
  bool _burstActive = true;
  double _burstLeft = 1000000000;

  void addRealTo(Float64List dst, int n, double amp) {
    _advanceBurst(n / fs);

    final targetEnv = _burstActive ? 1.0 : 0.0;
    final step = _twoPi / fs;
    var env = _env;
    var left = _left;
    var freq = _freq;
    final phase = _phase;
    var cosP = math.cos(phase);
    var sinP = math.sin(phase);
    var dCos = math.cos(step * freq);
    var dSin = math.sin(step * freq);

    for (var i = 0; i < n; i++) {
      if (left <= 0.0) {
        left += _sps;
        freq = rng.nextDouble() < 0.5 ? rtty.markHz : rtty.spaceHz;
        dCos = math.cos(step * freq);
        dSin = math.sin(step * freq);
      }
      left -= 1.0;
      env = targetEnv + (env - targetEnv) * _edgeDecay;
      dst[i] += amp * env * cosP;
      final nextCos = cosP * dCos - sinP * dSin;
      sinP = sinP * dCos + cosP * dSin;
      cosP = nextCos;
    }

    _env = env;
    _left = left;
    _freq = freq;
    _phase = math.atan2(sinP, cosP);
  }

  void _advanceBurst(double dt) {
    if (!rtty.intermittent) return;
    _burstLeft -= dt;
    if (_burstLeft > 0) return;
    _burstActive = !_burstActive;
    _burstLeft = _burstActive ? rng.uniform(1.8, 4.2) : rng.uniform(3.5, 7.5);
  }
}
