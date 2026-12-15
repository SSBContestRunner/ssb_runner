part of 'ssb_baseband_sim.dart';

// ---------------------------------------------------------------------------
// Synthetic Analytic Formant Voice (Co-channel & Adjacent-channel SSB QRM)
// ---------------------------------------------------------------------------

/// Voicing parameters of one synthetic voice.
class _VoiceShape {
  const new({
    this.f0 = 115.0,
    this.turnPauses = true,
    this.maxHarmonicHz = double.infinity,
  });

  /// Resting fundamental, in Hz.
  final double f0;

  /// Whether the speaker pauses between overs.
  final bool turnPauses;

  /// Harmonics above this frequency are never rendered.
  final double maxHarmonicHz;
}

/// Buffers of one rendered voice block.
class _VoiceFrame {
  new(int n) : re = Float64List(n), im = Float64List(n), env = Float64List(n);

  final Float64List re;
  final Float64List im;
  final Float64List env;
}

class _VoiceSynthSource {
  new({required this.fs, required this.rng, required this.shape})
    : _f0Cur = shape.f0,
      _f0Target = shape.f0 {
    // 32 harmonics (115 Hz * 32 = 3680 Hz, well inside 24 kHz Nyquist).
    _hamp = Float64List(_nh);
    var sumSq = 0.0;
    for (var k = 0; k < _nh; k++) {
      final a = 1.0 / (k + 1);
      _hamp[k] = a;
      sumSq += a * a;
    }
    final invNorm = 1.0 / math.sqrt(sumSq);
    _phRe = Float64List(_nh);
    _phIm = Float64List(_nh);
    for (var k = 0; k < _nh; k++) {
      _hamp[k] *= invNorm;
      final ph = rng.nextDouble() * _twoPi;
      _phRe[k] = math.cos(ph);
      _phIm[k] = math.sin(ph);
    }

    final initialVowel = _vowels[rng.nextInt(_vowels.length)];
    _form = List<double>.of(initialVowel);
    _targetForm = List<double>.of(initialVowel);
    _ziRe = List<Float64List>.generate(3, (_) => Float64List(2));
    _ziIm = List<Float64List>.generate(3, (_) => Float64List(2));

    _burstPhase = Float64List(3);
    for (var i = 0; i < 3; i++) {
      _burstPhase[i] = rng.nextDouble() * _twoPi;
    }
  }

  static const int _nh = 32;
  static const List<List<double>> _vowels = <List<double>>[
    <double>[730, 1090, 2440], // a
    <double>[530, 1840, 2480], // e
    <double>[270, 2290, 3010], // i
    <double>[570, 840, 2410], // o
    <double>[300, 870, 2240], // u
  ];
  static const List<double> _qs = <double>[9, 11, 13];
  static const List<double> _gains = <double>[1, 0.70, 0.45];
  static const List<double> _burstFreqs = <double>[1800, 2200, 2600];

  final int fs;
  final _GaussianRng rng;
  final _VoiceShape shape;

  double _f0Cur;
  double _f0Target;
  late final Float64List _hamp;
  late final Float64List _phRe;
  late final Float64List _phIm;

  late final List<double> _form;
  late List<double> _targetForm;
  double _formLeft = 0;
  late final List<Float64List> _ziRe;
  late final List<Float64List> _ziIm;

  double _env = 0;
  bool _on = false;
  double _segLeft = 0;
  int _syllablesInTurn = 0;
  double _amp = 1;
  double _burstLeft = 0;
  late final Float64List _burstPhase;

  (Float64List, Float64List) process(int n) {
    final dt = n / fs;
    _advanceSegment(dt);

    final out = _VoiceFrame(n);
    _renderEnvelope(out);
    final (srcRe, srcIm) = _renderHarmonics(n);
    _driftFormants(dt);
    _shapeFormants(out, srcRe, srcIm);
    _applyEnvelope(out);
    _addBurst(out, dt);
    return (out.re, out.im);
  }

  void _applyEnvelope(_VoiceFrame out) {
    for (var i = 0; i < out.re.length; i++) {
      final e = out.env[i];
      out.re[i] *= e;
      out.im[i] *= e;
    }
  }

  /// Syllable & natural over/turn state machine.
  void _advanceSegment(double dt) {
    if (_segLeft <= 0.0) {
      _startSegment();
    }
    _segLeft -= dt;
  }

  void _startSegment() {
    if (!_on) {
      _on = true;
      _segLeft = rng.uniform(0.10, 0.32);
      _amp = rng.uniform(0.45, 1);
      _f0Target = shape.f0 * rng.uniform(0.85, 1.15);
      _burstLeft = 0.04;
      return;
    }
    _on = false;
    _syllablesInTurn++;
    if (shape.turnPauses && _syllablesInTurn >= 4 + rng.nextInt(7)) {
      _syllablesInTurn = 0;
      _segLeft = rng.uniform(0.75, 2.2);
      return;
    }
    _segLeft = rng.uniform(0.05, 0.16);
  }

  void _renderEnvelope(_VoiceFrame out) {
    final target = _on ? _amp : 0.0;
    final tau = target > _env ? 0.025 : 0.050;
    final kk = math.exp(-1.0 / (tau * fs));
    var env = _env;
    for (var i = 0; i < out.env.length; i++) {
      env = target + (env - target) * kk;
      out.env[i] = env;
    }
    _env = env;
  }

  /// Analytic harmonic glottal source via fast complex phasor recurrence.
  (Float64List, Float64List) _renderHarmonics(int n) {
    _f0Cur += (_f0Target - _f0Cur) * 0.05;
    final srcRe = Float64List(n);
    final srcIm = Float64List(n);
    final baseOmega = _twoPi * _f0Cur / fs;
    final harmonicLimit = shape.maxHarmonicHz.isFinite
        ? (shape.maxHarmonicHz / _f0Cur).floor().clamp(1, _nh)
        : _nh;

    for (var k = 0; k < harmonicLimit; k++) {
      final amp = _hamp[k];
      final w = baseOmega * (k + 1);
      final dCos = math.cos(w);
      final dSin = math.sin(w);
      var re = _phRe[k];
      var im = _phIm[k];
      for (var i = 0; i < n; i++) {
        srcRe[i] += amp * re;
        srcIm[i] += amp * im;
        final nextRe = re * dCos - im * dSin;
        final nextIm = re * dSin + im * dCos;
        re = nextRe;
        im = nextIm;
      }
      // Re-normalize phasor once per block to prevent floating-point drift.
      final norm = 1.0 / math.sqrt(re * re + im * im);
      _phRe[k] = re * norm;
      _phIm[k] = im * norm;
    }
    return (srcRe, srcIm);
  }

  /// Slow vowel transition: three formant centres drift between vowels.
  void _driftFormants(double dt) {
    if (_formLeft <= 0.0) {
      _targetForm = List<double>.of(_vowels[rng.nextInt(_vowels.length)]);
      _formLeft = rng.uniform(0.12, 0.30);
    }
    _formLeft -= dt;
    for (var i = 0; i < 3; i++) {
      _form[i] += (_targetForm[i] - _form[i]) * 0.25;
    }
  }

  /// Three parallel analytic peaking formant resonators (scipy iirpeak).
  void _shapeFormants(_VoiceFrame out, Float64List srcRe, Float64List srcIm) {
    final n = out.re.length;
    for (var f = 0; f < 3; f++) {
      final freq = _form[f].clamp(100.0, fs * 0.45);
      final w0 = _twoPi * freq / fs;
      final beta = math.tan((w0 / _qs[f]) * 0.5);
      final g = 1.0 / (1.0 + beta);
      final b0 = 1.0 - g;
      final b2 = -b0;
      final a1 = -2.0 * g * math.cos(w0);
      final a2 = 2.0 * g - 1.0;
      final gain = _gains[f];

      final zRe = _ziRe[f];
      final zIm = _ziIm[f];
      var z1Re = zRe[0];
      var z2Re = zRe[1];
      var z1Im = zIm[0];
      var z2Im = zIm[1];

      for (var i = 0; i < n; i++) {
        final xr = srcRe[i];
        final yr = b0 * xr + z1Re;
        z1Re = -a1 * yr + z2Re;
        z2Re = b2 * xr - a2 * yr;
        out.re[i] += gain * yr;

        final xi = srcIm[i];
        final yi = b0 * xi + z1Im;
        z1Im = -a1 * yi + z2Im;
        z2Im = b2 * xi - a2 * yi;
        out.im[i] += gain * yi;
      }

      zRe[0] = z1Re;
      zRe[1] = z2Re;
      zIm[0] = z1Im;
      zIm[1] = z2Im;
    }
  }

  /// Short analytic fricative onset burst (1.8 / 2.2 / 2.6 kHz).
  void _addBurst(_VoiceFrame out, double dt) {
    if (_burstLeft <= 0.0) return;
    final nb = math.min(out.re.length, (_burstLeft * fs).round());
    if (nb > 0) {
      for (var b = 0; b < 3; b++) {
        _addBurstTone(out, b, nb);
      }
    }
    _burstLeft -= dt;
  }

  void _addBurstTone(_VoiceFrame out, int band, int nb) {
    final w = _twoPi * _burstFreqs[band] / fs;
    final p0 = _burstPhase[band];
    for (var i = 0; i < nb; i++) {
      final ph = w * i + p0;
      final e = 0.05 * out.env[i];
      out.re[i] += e * math.cos(ph);
      out.im[i] += e * math.sin(ph);
    }
    _burstPhase[band] = (p0 + w * nb) % _twoPi;
  }
}
