import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_if_filter.dart';
import 'package:ssb_runner/audio/ssb_sim_config.dart';

export 'package:ssb_runner/audio/ssb_sim_config.dart';

part 'ssb_baseband_calibration.dart';
part 'ssb_baseband_mix.dart';
part 'ssb_baseband_output.dart';
part 'ssb_baseband_qrm.dart';
part 'ssb_baseband_sources.dart';
part 'ssb_baseband_voice.dart';

/// Complex-baseband HF SSB receiver noise & interference simulator.
///
/// Every signal is placed in baseband and passed through one shared 8th-order
/// Elliptic IF bandpass filter (`SsbEllipticIfFilter`), so filter skirts,
/// sferic ringing, adjacent-channel leak and splatter share the exact same
/// physical receiver response.
class SsbBasebandSimulator {
  new(this.config)
    : _fs = config.sampleRate,
      _ifChain = SsbEllipticIfFilter(
        passband: SsbIfPassband(
          sampleRate: config.sampleRate,
          lowHz: config.receiver.passband.lowHz,
          highHz: config.highHz,
        ),
      ) {
    final seed = config.receiver.session.seed;
    _rng = _GaussianRng(seed);
    final split = config.receiver.randomStreamVersion >= 2;
    _splatterRng = split ? _GaussianRng(seed ^ 0x61DB) : _rng;
    _jitterRng = split ? _GaussianRng(seed ^ 0x71F1) : _rng;
    _initNoiseFloor();
    _initSferic();
    _initHeterodyne();
    _initCw();
    _initRtty();
    _initVoiceLayers();
    _initAgc();
  }

  final SsbSimConfig config;
  final int _fs;

  /// White-noise stream; the legacy layout shares it with splatter and jitter.
  late final _GaussianRng _rng;

  /// Splatter stream; identical to [_rng] on the legacy layout.
  late final _GaussianRng _splatterRng;

  /// Voice / adjacent pitch-jitter stream; shared on the legacy layout.
  late final _GaussianRng _jitterRng;
  final SsbEllipticIfFilter _ifChain;

  late final double _noiseGain;
  late final double _noiseAmp;

  _SfericSource? _sferic;
  double _qrnGain = 0;

  _HeterodyneSource? _het;
  double _hetAmp = 0;

  _CwQrmSource? _cw;
  double _cwAmp = 0;

  _RttyQrmSource? _rtty;
  double _rttyAmp = 0;

  double _voiceBeta = 0;
  double _voiceUnitRms = 1;

  _VoiceSynthSource? _voice;
  double _voiceGain = 0;

  _VoiceSynthSource? _adj;
  double _adjGain = 0;
  double _adjLeakGain = 0;
  double _splatterAmp = 0;
  double _splEnv = 0;

  _SimpleAgc? _agc;

  int _sampleIndex = 0;

  /// Post-IF RMS of the white-noise floor alone, in full-scale units.
  double get _floorRms => config.receiver.passband.noiseFloorRms;

  /// Generates [n] post-IF audio samples into a fresh [Float64List].
  Float64List generateBlock(int n) {
    final rfRe = Float64List(n);
    final t0 = _sampleIndex;

    // 1. Complex Gaussian white noise floor: Re((amp / sqrt(2)) * (N + jN)).
    // Disabling the hiss keeps the stream position untouched so QRN and QRM
    // render the same sequence with or without the white-noise floor.
    if (config.receiver.passband.hissEnabled) {
      final whiteScale = _noiseAmp * math.sqrt1_2;
      for (var i = 0; i < n; i++) {
        rfRe[i] = _rng.nextGaussian() * whiteScale;
      }
    }

    _addSferic(rfRe, n);
    _addHeterodyne(rfRe, n, t0);
    _addCw(rfRe, n, t0);
    _addRtty(rfRe, n);
    _addVoice(rfRe, n, t0);
    _addAdjacent(rfRe, n, t0);

    // 8. Real 8th-order Elliptic IF bandpass filter + product detector Re(y).
    // Since the IF filter coefficients are real, Re(H(x)) == H(Re(x)) exactly.
    _ifChain.processInPlace(rfRe, n);
    _agc?.processInPlace(rfRe, n);

    _sampleIndex += n;
    return rfRe;
  }

  /// QRN: Poisson lognormal sferics with dual-pole exponential decay.
  void _addSferic(Float64List dst, int n) {
    final sferic = _sferic;
    if (sferic == null || _qrnGain <= 0) return;
    sferic.addRealTo(dst, n, _qrnGain);
  }

  /// Heterodyne carrier beat.
  void _addHeterodyne(Float64List dst, int n, int t0) {
    final het = _het;
    if (het == null || _hetAmp <= 0) return;
    het.addRealTo(dst, n, t0, _hetAmp);
  }

  /// Morse CW QRM.
  void _addCw(Float64List dst, int n, int t0) {
    final cw = _cw;
    if (cw == null || _cwAmp <= 0) return;
    cw.addRealTo(dst, n, t0, _cwAmp);
  }

  /// RTTY QRM.
  void _addRtty(Float64List dst, int n) {
    final rtty = _rtty;
    if (rtty == null || _rttyAmp <= 0) return;
    rtty.addRealTo(dst, n, _rttyAmp);
  }

  /// Co-channel / off-frequency synthetic voice QRM.
  void _addVoice(Float64List dst, int n, int t0) {
    final voice = _voice;
    if (voice == null || _voiceGain <= 0) return;
    final (vRe, vIm) = voice.process(n);
    _addPlacedReal(dst, vRe, vIm, (
      fs: _fs,
      offsetHz: config.qrm.voice.offsetHz,
      sampleIndex: t0,
      gain: _voiceGain,
    ));
  }

  /// Adjacent-channel voice + stopband skirt leak + gated splatter.
  void _addAdjacent(Float64List dst, int n, int t0) {
    final adj = _adj;
    if (adj == null || _adjGain <= 0) return;
    final adjacent = config.output.adjacent;
    final (aRe, aIm) = adj.process(n);
    _addPlacedReal(dst, aRe, aIm, (
      fs: _fs,
      offsetHz: adjacent.offsetHz,
      sampleIndex: t0,
      gain: _adjGain,
    ));
    if (_adjLeakGain > 0) {
      _addPlacedReal(dst, aRe, aIm, (
        fs: _fs,
        offsetHz: adjacent.leakOffsetHz,
        sampleIndex: t0,
        gain: _adjLeakGain,
      ));
    }
    if (_splatterAmp > 0) {
      _addSplatter(dst, n, aRe, aIm);
    }
  }

  void _addSplatter(Float64List dst, int n, Float64List aRe, Float64List aIm) {
    var sumSq = 0.0;
    for (var i = 0; i < n; i++) {
      sumSq += aRe[i] * aRe[i] + aIm[i] * aIm[i];
    }
    final ar = math.sqrt(sumSq / n + 1e-20);
    _splEnv = 0.85 * _splEnv + 0.15 * ar;
    final gate = math.min(2, _splEnv / (_voiceUnitRms + 1e-9));
    final splScale = _splatterAmp * gate * math.sqrt1_2;
    for (var i = 0; i < n; i++) {
      dst[i] += _splatterRng.nextGaussian() * splScale;
    }
  }

  /// Renders a seamlessly loopable 16-bit little-endian mono PCM buffer.
  Uint8List renderLoopPcm(Duration duration) {
    final (:loopSamples, :fadeSamples, :totalSamples) = _loopLayout(duration);
    if (loopSamples <= 0) return Uint8List(0);

    _warmUp();
    final raw = _renderRaw(totalSamples);
    final loop = _crossfadeSeam(raw, loopSamples, fadeSamples);

    // Smooth look-ahead peak guard: leaves 99.9% of samples untouched at unity
    // gain and smoothly lowers gain only on rare extreme crashes, preserving
    // the full -60 dB elliptic IF stopband skirts without harmonic distortion.
    _limitPeaksLookAhead(loop, config.output.guard.peakCeiling, _fs);
    return _toPcm16(loop, loopSamples);
  }

  /// Asynchronous, cooperatively yielding variant of [renderLoopPcm].
  ///
  /// Used when no dedicated worker is available. Instead of a fixed 1 s slice,
  /// the render watches its own budget and yields once it has spent [budget] of
  /// main-thread time (design §2.4), so a `ScriptProcessorNode` audio callback
  /// never starves. Output bytes are identical to [renderLoopPcm].
  Future<Uint8List> renderLoopPcmAsync(
    Duration duration, {
    Duration budget = const Duration(milliseconds: 6),
    bool Function()? isAudioActive,
  }) async {
    final (:loopSamples, :fadeSamples, :totalSamples) = _loopLayout(duration);
    if (loopSamples <= 0) return Uint8List(0);

    final renderBudget = _RenderBudget(
      watch: Stopwatch()..start(),
      limit: budget,
      isAudioActive: isAudioActive,
    );
    await _warmUpAsync(renderBudget);
    final raw = await _renderRawAsync(totalSamples, renderBudget);
    final loop = await _crossfadeSeamAsync(
      raw,
      loopSamples,
      fadeSamples,
      renderBudget,
    );
    await _limitPeaksLookAheadAsync(
      loop,
      config.output.guard.peakCeiling,
      _fs,
      renderBudget,
    );
    return await _toPcm16Async(loop, loopSamples, renderBudget);
  }

  /// Sample counts of one render: loop, seam fade and loop plus fade.
  ({int loopSamples, int fadeSamples, int totalSamples}) _loopLayout(
    Duration duration,
  ) {
    final loopSamples = _fs * duration.inMilliseconds ~/ 1000;
    final requestedFade = math.max(
      1,
      _fs * config.output.guard.seamFadeMs ~/ 1000,
    );
    final fadeSamples = math.min(requestedFade, math.max(1, loopSamples ~/ 4));
    return (
      loopSamples: loopSamples,
      fadeSamples: fadeSamples,
      totalSamples: loopSamples + fadeSamples,
    );
  }

  /// Warms the elliptic IF filter and envelopes (0.35 s) so sample 0 begins in
  /// steady state without start-up transient.
  int _warmupSamples() => (_fs * 0.35).round();

  void _warmUp() {
    final blockSize = config.receiver.session.blockSize;
    final warmupSamples = _warmupSamples();
    var warmed = 0;
    while (warmed < warmupSamples) {
      final take = math.min(blockSize, warmupSamples - warmed);
      generateBlock(take);
      warmed += take;
    }
  }

  Future<void> _warmUpAsync(_RenderBudget budget) async {
    final blockSize = config.receiver.session.blockSize;
    final warmupSamples = _warmupSamples();
    var warmed = 0;
    while (warmed < warmupSamples) {
      final take = math.min(blockSize, warmupSamples - warmed);
      generateBlock(take);
      warmed += take;
      await budget.yieldIfExpired();
    }
  }

  Float64List _renderRaw(int totalSamples) {
    final blockSize = config.receiver.session.blockSize;
    final raw = Float64List(totalSamples);
    var offset = 0;
    while (offset < totalSamples) {
      final take = math.min(blockSize, totalSamples - offset);
      raw.setRange(offset, offset + take, generateBlock(take));
      offset += take;
    }
    return raw;
  }

  Future<Float64List> _renderRawAsync(
    int totalSamples,
    _RenderBudget budget,
  ) async {
    final blockSize = config.receiver.session.blockSize;
    final raw = Float64List(totalSamples);
    var offset = 0;
    while (offset < totalSamples) {
      final take = math.min(blockSize, totalSamples - offset);
      raw.setRange(offset, offset + take, generateBlock(take));
      offset += take;
      await budget.yieldIfExpired();
    }
    return raw;
  }
}
