part of 'ssb_baseband_sim.dart';

/// Converts a level in dB to a linear amplitude.
double _db2lin(double db) => math.pow(10.0, db / 20.0).toDouble();

/// True when [db] is above the silence sentinel.
bool _isLayerOn(double db) => db > -120.0;

const int _sfericCalibrationSeed = 0x6F11;
const int _voiceCalibrationSeed = 0x8D06;

/// Standard production passband: 24 kHz, 300–2700 Hz elliptic IF.
const String _standardPassbandKey = '24000|300.00|2700.00';

/// Cache key of one shipped calibration preset.
String _sfericBetaKey(int fs, SsbSimConfig config) {
  final passband = config.receiver.passband;
  final sferic = config.qrn.sferic;
  final decay = config.qrn.decay;
  return '$fs|${passband.lowHz.toStringAsFixed(2)}|'
      '${config.highHz.toStringAsFixed(2)}|'
      '${sferic.rate.toStringAsFixed(4)}|'
      '${decay.tauFast.toStringAsFixed(6)}|'
      '${decay.tauSlow.toStringAsFixed(6)}|'
      '${decay.slowWeight.toStringAsFixed(4)}|'
      '${sferic.sigma.toStringAsFixed(4)}';
}

/// Pre-measured calibration constants for the standard production parameter
/// sets (design "web_first_launch_audio_sync_design.md" §2.1.4).
///
/// Calibration is pure, deterministic DSP: the output only depends on
/// `(sampleRate, lowHz, highHz)` and the QRN parameters, so the results can be
/// shipped instead of re-derived. This removes the ~130–150 ms first-construct
/// cost (228k samples) from the RUN tap and from a cold noise-bed worker.
///
/// `test/audio/calibration_presets_test.dart` re-derives every value with the
/// live code and asserts the difference stays below `1e-6`, so editing the
/// filters without refreshing these tables fails the build.
const Map<String, double> _noiseGainPresets = <String, double>{
  _standardPassbandKey: 0.31494423818870443,
};

const Map<String, (double, double)> _voiceBetaPresets =
    <String, (double, double)>{
      _standardPassbandKey: (0.07004435512727934, 0.10274773713249756),
    };

const Map<String, double> _sfericBetaPresets = <String, double>{
  '24000|300.00|2700.00|1.5000|0.002200|0.010000|0.3500|1.4500':
      0.01677851444372743,
  '24000|300.00|2700.00|3.5000|0.002200|0.010000|0.3500|1.4500':
      0.04734839862230886,
  '24000|300.00|2700.00|5.5000|0.002200|0.010000|0.3500|1.4500':
      0.09109956507571411,
};

/// Test hook: toggles the preset short-circuit so a test can compare the
/// shipped constants with a live re-derivation.
bool _calibrationPresetsEnabled = true;

void debugSetSsbCalibrationPresets({required bool enabled}) {
  _calibrationPresetsEnabled = enabled;
}

void debugClearSsbCalibrationCaches() {
  _sfericBetaCache.clear();
  _voiceBetaCache.clear();
  _noiseGainCache.clear();
}

/// Calibration constants actually used by [config], resolved through the same
/// caches as playback. Intended for the preset accuracy test.
Map<String, double> debugSsbCalibrationSnapshot(SsbSimConfig config) {
  final simulator = SsbBasebandSimulator(config);
  final sferic = config.qrn.sferic;
  final hasQrn = _isLayerOn(sferic.db) && sferic.rate > 0;
  return <String, double>{
    'noiseGain': simulator._noiseGain,
    'sfericBeta': hasQrn
        ? _measureSfericBeta(
            simulator._fs,
            simulator.config,
            simulator._ifChain,
          )
        : 0.0,
    'voiceBeta': simulator._voiceBeta,
    'voiceUnitRms': simulator._voiceUnitRms,
  };
}

final Map<String, double> _sfericBetaCache = <String, double>{};
final Map<String, (double, double)> _voiceBetaCache =
    <String, (double, double)>{};

final Map<String, double> _noiseGainCache = <String, double>{};

double _cachedNoiseGain(int fs, double lo, double hi) {
  final key = '$fs|${lo.toStringAsFixed(2)}|${hi.toStringAsFixed(2)}';
  final cached = _noiseGainCache[key];
  if (cached != null) return cached;

  final preset = _calibrationPresetsEnabled ? _noiseGainPresets[key] : null;
  if (preset != null) {
    _noiseGainCache[key] = preset;
    return preset;
  }

  final chain = SsbEllipticIfFilter(
    passband: SsbIfPassband(sampleRate: fs, lowHz: lo, highHz: hi),
  );
  final rng = _GaussianRng(1234);
  final buf = Float64List(fs);
  for (var i = 0; i < fs; i++) {
    buf[i] = rng.nextGaussian() * math.sqrt1_2;
  }
  chain.processInPlace(buf, fs);
  var sumSq = 0.0;
  for (var i = 0; i < fs; i++) {
    sumSq += buf[i] * buf[i];
  }
  final gain = math.sqrt(sumSq / fs + 1e-20);
  _noiseGainCache[key] = gain;
  return gain;
}

/// Measures the post-IF RMS that one unit-amplitude sferic train produces.
double _measureSfericBeta(
  int fs,
  SsbSimConfig config,
  SsbEllipticIfFilter chain,
) {
  final key = _sfericBetaKey(fs, config);
  final cached = _sfericBetaCache[key];
  if (cached != null) {
    return cached;
  }
  final preset = _calibrationPresetsEnabled ? _sfericBetaPresets[key] : null;
  if (preset != null) {
    _sfericBetaCache[key] = preset;
    return preset;
  }

  final probe = chain.clone();
  final src = _SfericSource(
    fs: fs,
    // Fixed calibration seed: the measured gain is a property of the source
    // parameters, not of the session, so every session can share it.
    seed: _sfericCalibrationSeed,
    qrn: config.qrn,
  );
  final blockSize = config.receiver.session.blockSize;
  const seconds = 6.0;
  final blocks = (seconds * fs / blockSize).round();
  final buf = Float64List(blockSize);
  var totalSq = 0.0;
  var count = 0;
  for (var b = 0; b < blocks; b++) {
    buf.fillRange(0, blockSize, 0);
    src.addRealTo(buf, blockSize, 1);
    probe.processInPlace(buf, blockSize);
    for (var i = 0; i < blockSize; i++) {
      totalSq += buf[i] * buf[i];
    }
    count += blockSize;
  }
  final beta = count > 0 ? math.sqrt(totalSq / count) : 1.0;
  _sfericBetaCache[key] = beta;
  return beta;
}

/// Measures the post-IF RMS and the baseband unit RMS of one synthetic voice.
(double, double) _measureVoiceBeta(
  int fs,
  SsbSimConfig config,
  SsbEllipticIfFilter chain,
) {
  final key = _voiceBetaKey(fs, config);
  final cached = _voiceBetaCache[key];
  if (cached != null) {
    return cached;
  }
  final preset = _calibrationPresetsEnabled ? _voiceBetaPresets[key] : null;
  if (preset != null) {
    _voiceBetaCache[key] = preset;
    return preset;
  }

  final measured = _probeVoiceBeta(fs, config, chain);
  _voiceBetaCache[key] = measured;
  return measured;
}

String _voiceBetaKey(int fs, SsbSimConfig config) {
  final passband = config.receiver.passband;
  return '$fs|${passband.lowHz.toStringAsFixed(2)}|'
      '${config.highHz.toStringAsFixed(2)}';
}

/// Drives one voice through a clone of the IF chain and measures both RMS
/// values the level calibration needs.
(double, double) _probeVoiceBeta(
  int fs,
  SsbSimConfig config,
  SsbEllipticIfFilter chain,
) {
  final probe = chain.clone();
  final vs = _VoiceSynthSource(
    fs: fs,
    // Fixed calibration seed, shared by every session with this passband.
    rng: _GaussianRng(_voiceCalibrationSeed),
    shape: _VoiceShape(turnPauses: false, maxHarmonicHz: config.highHz),
  );
  final blockSize = config.receiver.session.blockSize;
  const seconds = 2.5;
  final blocks = (seconds * fs / blockSize).round();
  final rf = Float64List(blockSize);
  var totalSq = 0.0;
  var unitSq = 0.0;
  var count = 0;
  var t0 = 0;
  for (var b = 0; b < blocks; b++) {
    final (vRe, vIm) = vs.process(blockSize);
    for (var i = 0; i < blockSize; i++) {
      unitSq += vRe[i] * vRe[i] + vIm[i] * vIm[i];
    }
    rf.fillRange(0, blockSize, 0);
    _addPlacedReal(rf, vRe, vIm, (
      fs: fs,
      offsetHz: 1000,
      sampleIndex: t0,
      gain: 1,
    ));
    probe.processInPlace(rf, blockSize);
    for (var i = 0; i < blockSize; i++) {
      totalSq += rf[i] * rf[i];
    }
    count += blockSize;
    t0 += blockSize;
  }
  return (
    count > 0 ? math.sqrt(totalSq / count) : 1.0,
    count > 0 ? math.sqrt(unitSq / count) : 1.0,
  );
}
