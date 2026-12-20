part of 'ssb_baseband_sim.dart';

// ---------------------------------------------------------------------------
// Deterministic Gaussian / Poisson RNG
// ---------------------------------------------------------------------------

class _GaussianRng {
  new(int seed) : _random = math.Random(seed);

  final math.Random _random;
  bool _hasSpare = false;
  double _spare = 0;

  double nextDouble() => _random.nextDouble();

  int nextInt(int max) => _random.nextInt(max);

  double uniform(double lo, double hi) => lo + _random.nextDouble() * (hi - lo);

  double nextGaussian() {
    if (_hasSpare) {
      _hasSpare = false;
      return _spare;
    }
    double u1;
    do {
      u1 = _random.nextDouble();
    } while (u1 <= 1e-12);
    final u2 = _random.nextDouble();
    final r = math.sqrt(-2.0 * math.log(u1));
    final theta = _twoPi * u2;
    _spare = r * math.sin(theta);
    _hasSpare = true;
    return r * math.cos(theta);
  }

  /// Knuth exact Poisson draw for small lambda (lambda <= 20).
  int nextPoisson(double lambda) {
    if (lambda <= 0) return 0;
    final l = math.exp(-lambda);
    var k = 0;
    var p = 1.0;
    do {
      k++;
      p *= _random.nextDouble();
    } while (p > l);
    return k - 1;
  }
}

// ---------------------------------------------------------------------------
// QRN: Sferics (Poisson lognormal impulses -> dual-pole exponential decay)
// ---------------------------------------------------------------------------

class _SfericSource {
  new({required this.fs, required int seed, required SsbQrnConfig qrn})
    : rate = qrn.sferic.rate,
      sigma = qrn.sferic.sigma,
      slowWeight = qrn.decay.slowWeight,
      _p1 = math.exp(-1.0 / (qrn.decay.tauFast * fs)),
      _p2 = math.exp(-1.0 / (qrn.decay.tauSlow * fs)),
      _rng = _GaussianRng(seed);

  final int fs;
  final double rate;
  final double slowWeight;
  final double sigma;

  final double _p1;
  final double _p2;
  final _GaussianRng _rng;

  double _y1 = 0;
  double _y2 = 0;

  void addRealTo(Float64List dst, int n, double gain) {
    final k = _rng.nextPoisson(rate * n / fs);
    Float64List? imp;
    if (k > 0) {
      imp = Float64List(n);
      for (var m = 0; m < k; m++) {
        final idx = _rng.nextInt(n);
        // Heavy-tailed lognormal amplitude matching ssb_noise_sim.py (sigma=1.45),
        // with only a safety guard against extreme float outliers.
        final amp = math.min(180, math.exp(_rng.nextGaussian() * sigma));
        final phase = _rng.nextDouble() * _twoPi;
        imp[idx] += amp * math.cos(phase);
      }
    }

    var y1 = _y1;
    var y2 = _y2;
    final p1 = _p1;
    final p2 = _p2;
    final w2 = slowWeight;
    if (imp == null) {
      for (var i = 0; i < n; i++) {
        y1 = p1 * y1;
        y2 = p2 * y2;
        dst[i] += gain * (y1 + w2 * y2);
      }
    } else {
      for (var i = 0; i < n; i++) {
        final x = imp[i];
        y1 = x + p1 * y1;
        y2 = x + p2 * y2;
        dst[i] += gain * (y1 + w2 * y2);
      }
    }
    _y1 = y1;
    _y2 = y2;
  }
}

// ---------------------------------------------------------------------------
// QRM: Heterodyne Carrier Beat
// ---------------------------------------------------------------------------

class _HeterodyneSource {
  new({required this.fs, required this.freqHz, required int seed})
    : _phase0 = math.Random(seed).nextDouble() * _twoPi;

  final int fs;
  final double freqHz;
  final double _phase0;

  void addRealTo(Float64List dst, int n, int t0, double amp) {
    // The ionospheric wander and slow fade are evaluated once per block
    // (~10 ms at the default size): they are sub-hertz, so a block-rate update
    // is inaudible and removes three `sin` reaches per sample. The carrier
    // itself is advanced with a complex phasor recurrence.
    final midSeconds = (t0 + n / 2.0) / fs;
    final pm =
        1.6 * math.sin(_twoPi * 0.21 * midSeconds) +
        0.4 * math.sin(_twoPi * 0.53 * midSeconds + 1.1);
    final fade = 1.0 + 0.08 * math.sin(_twoPi * 0.37 * midSeconds);
    final theta = _twoPi * freqHz * t0 / fs + pm + _phase0;
    final dCos = math.cos(_twoPi * freqHz / fs);
    final dSin = math.sin(_twoPi * freqHz / fs);
    var cosT = math.cos(theta);
    var sinT = math.sin(theta);
    final scaled = amp * fade;

    for (var i = 0; i < n; i++) {
      dst[i] += scaled * cosT;
      final nextCos = cosT * dCos - sinT * dSin;
      sinT = sinT * dCos + cosT * dSin;
      cosT = nextCos;
    }
  }
}

// ---------------------------------------------------------------------------
// Source construction (kept out of the constructor to bound its complexity)
// ---------------------------------------------------------------------------

extension _SourceInit on SsbBasebandSimulator {
  void _initNoiseFloor() {
    final passband = config.receiver.passband;
    _noiseGain = _cachedNoiseGain(_fs, passband.lowHz, config.highHz);
    _noiseAmp = passband.noiseFloorRms / _noiseGain;
  }

  void _initSferic() {
    final sferic = config.qrn.sferic;
    if (!_isLayerOn(sferic.db) || sferic.rate <= 0) return;
    _sferic = _SfericSource(
      fs: _fs,
      seed: config.receiver.session.seed ^ 0x11B3,
      qrn: config.qrn,
    );
    final beta = _measureSfericBeta(_fs, config, _ifChain);
    _qrnGain = beta > 0 ? (_floorRms * _db2lin(sferic.db)) / beta : 0.0;
  }

  void _initHeterodyne() {
    final het = config.qrm.heterodyne;
    if (!_isLayerOn(het.db)) return;
    _het = _HeterodyneSource(
      fs: _fs,
      freqHz: het.freqHz,
      seed: config.receiver.session.seed ^ 0x19E7,
    );
    _hetAmp = _floorRms * _db2lin(het.db) * math.sqrt2;
  }

  void _initCw() {
    final cw = config.qrm.cw;
    if (!_isLayerOn(cw.db)) return;
    _cw = _CwQrmSource(
      fs: _fs,
      rng: _GaussianRng(config.receiver.session.seed ^ 0x21D5),
      cw: cw,
    );
    _cwAmp = _floorRms * _db2lin(cw.db) * math.sqrt2;
  }

  void _initRtty() {
    final rtty = config.qrm.rtty;
    if (!_isLayerOn(rtty.db)) return;
    _rtty = _RttyQrmSource(
      fs: _fs,
      rng: _GaussianRng(config.receiver.session.seed ^ 0x31F3),
      rtty: rtty,
    );
    _rttyAmp = _floorRms * _db2lin(rtty.db) * math.sqrt2;
  }

  void _initVoiceLayers() {
    final voice = config.qrm.voice;
    final adjacent = config.output.adjacent;
    final seed = config.receiver.session.seed;
    // Current streams fix the full pitch plan from the seed before checking
    // any switch, so toggling one voice layer never reshuffles the other.
    final split = !identical(_jitterRng, _rng);
    final voiceJitter = split ? _jitterRng.nextDouble() : null;
    final adjacentJitter = split ? _jitterRng.nextDouble() : null;
    _measureVoiceIfActive(voice, adjacent);
    _initVoiceSynth(voice, seed, voiceJitter);
    _initAdjacentIfActive(adjacent, seed, adjacentJitter);
  }

  void _measureVoiceIfActive(
    SsbVoiceQrmConfig voice,
    SsbAdjacentQrmConfig adjacent,
  ) {
    if (!_isLayerOn(voice.db) && !_isLayerOn(adjacent.db)) return;
    final (beta, unitRms) = _measureVoiceBeta(_fs, config, _ifChain);
    _voiceBeta = beta;
    _voiceUnitRms = unitRms;
  }

  void _initVoiceSynth(SsbVoiceQrmConfig voice, int seed, double? jitter) {
    if (!_isLayerOn(voice.db) || _voiceBeta <= 0) return;
    _voice = _VoiceSynthSource(
      fs: _fs,
      rng: _GaussianRng(seed ^ 0x41A9),
      shape: _VoiceShape(
        f0: 112.0 + ((jitter ?? _rng.nextDouble()) - 0.5) * 24.0,
        turnPauses: voice.turnPauses,
        maxHarmonicHz: config.highHz,
      ),
    );
    _voiceGain = _floorRms * _db2lin(voice.db) / _voiceBeta;
  }

  void _initAdjacentIfActive(
    SsbAdjacentQrmConfig adjacent,
    int seed,
    double? jitter,
  ) {
    if (!_isLayerOn(adjacent.db) || _voiceBeta <= 0) return;
    _initAdjacent(adjacent, seed, jitter ?? _rng.nextDouble());
  }

  void _initAdjacent(SsbAdjacentQrmConfig adjacent, int seed, double f0Jitter) {
    _adj = _VoiceSynthSource(
      fs: _fs,
      rng: _GaussianRng(seed ^ 0x51C7),
      shape: _VoiceShape(
        f0: 125.0 + (f0Jitter - 0.5) * 30.0,
        turnPauses: config.qrm.voice.turnPauses,
        maxHarmonicHz: config.highHz,
      ),
    );
    _adjGain = _floorRms * _db2lin(adjacent.db) / _voiceBeta;
    final leakDb = adjacent.leakDb;
    _adjLeakGain = leakDb == null ? 0 : _adjGain * _db2lin(-leakDb);
    if (_isLayerOn(config.output.guard.splatterDb)) {
      _splatterAmp =
          _floorRms * _db2lin(config.output.guard.splatterDb) / _noiseGain;
    }
  }

  void _initAgc() {
    if (!config.output.guard.enableAgc) return;
    _agc = _SimpleAgc(fs: _fs);
  }
}
