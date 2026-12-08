import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_if_filter.dart';

/// Sentinel dB level meaning an interference source is disabled.
const double ssbLayerOffDb = -200.0;

const double _twoPi = 2.0 * math.pi;

double _db2lin(double db) => math.pow(10.0, db / 20.0).toDouble();

bool _isLayerOn(double db) => db > -120.0;

/// Receiver sideband selection.
enum SsbSideband { usb, lsb }

/// Configuration for the complex-baseband HF SSB channel simulator.
///
/// Direct architectural port of the reference Python simulator
/// (`debug/ssb_noise_sim/ssb_noise_sim.py`): all noise and interference sources
/// are synthesized in baseband and passed through one shared 8th-order
/// Elliptic IF bandpass filter (300–2700 Hz by default) + product detector.
///
/// Level convention:
/// - [noiseFloorRms] is the post-IF audio RMS of the white-noise floor alone.
/// - Every `...Db` field is in dB **relative to [noiseFloorRms]** (post-IF
///   RMS, except [adjDb] which is pre-IF adjacent-channel level relative to
///   [noiseFloorRms]). Values <= -120 dB disable the layer.
class SsbSimConfig {
  const SsbSimConfig({
    this.sampleRate = 24000,
    this.blockSize = 256,
    this.sideband = SsbSideband.usb,
    this.lowHz = 300.0,
    this.bandwidthHz = 2400.0,
    this.noiseFloorRms = 0.12,
    this.qrnDb = 0.0,
    this.qrnRate = 4.0,
    this.qrnSigma = 1.45,
    this.qrnTauFast = 0.0022,
    this.qrnTauSlow = 0.010,
    this.qrnSlowWeight = 0.35,
    this.cwDb = ssbLayerOffDb,
    this.cwFreqHz = 700.0,
    this.cwWpm = 22.0,
    this.cwIntermittent = true,
    this.hetDb = ssbLayerOffDb,
    this.hetFreqHz = 850.0,
    this.rttyDb = ssbLayerOffDb,
    this.rttyMarkHz = 2125.0,
    this.rttySpaceHz = 2295.0,
    this.rttyIntermittent = true,
    this.voiceDb = ssbLayerOffDb,
    this.voiceOffsetHz = 120.0,
    this.voiceTurnPauses = true,
    this.adjDb = ssbLayerOffDb,
    this.adjOffsetHz = 4100.0,
    this.adjLeakDb = 28.0,
    this.adjLeakOffsetHz = 400.0,
    this.splatterDb = ssbLayerOffDb,
    this.seed = 0,
    this.seamFadeMs = 200,
    this.peakCeiling = 0.891,
    this.enableAgc = false,
  });

  final int sampleRate;
  final int blockSize;
  final SsbSideband sideband;
  final double lowHz;
  final double bandwidthHz;

  /// Post-IF RMS of the white-noise floor alone (full-scale units).
  final double noiseFloorRms;

  // QRN: Poisson lognormal sferics with dual-pole exponential decay.
  final double qrnDb;
  final double qrnRate;
  final double qrnSigma;
  final double qrnTauFast;
  final double qrnTauSlow;
  final double qrnSlowWeight;

  // CW QRM: Morse cadence with 4 ms keying edges.
  final double cwDb;
  final double cwFreqHz;
  final double cwWpm;
  final bool cwIntermittent;

  // Heterodyne carrier beat: crystal-stable with gentle ionospheric wander.
  final double hetDb;
  final double hetFreqHz;

  // RTTY QRM: 45.45 baud continuous-phase 2-FSK.
  final double rttyDb;
  final double rttyMarkHz;
  final double rttySpaceHz;
  final bool rttyIntermittent;

  // Co-channel / off-frequency synthetic formant voice QRM (unintelligible).
  final double voiceDb;
  final double voiceOffsetHz;
  final bool voiceTurnPauses;

  // Adjacent-channel synthetic SSB voice + stopband leak + gated splatter.
  final double adjDb;
  final double adjOffsetHz;
  final double adjLeakDb;
  final double adjLeakOffsetHz;
  final double splatterDb;

  final int seed;
  final int seamFadeMs;
  final double peakCeiling;
  final bool enableAgc;

  double get highHz => lowHz + math.max(600.0, bandwidthHz);

  SsbSimConfig copyWith({
    int? sampleRate,
    int? blockSize,
    SsbSideband? sideband,
    double? lowHz,
    double? bandwidthHz,
    double? noiseFloorRms,
    double? qrnDb,
    double? qrnRate,
    double? qrnSigma,
    double? qrnTauFast,
    double? qrnTauSlow,
    double? qrnSlowWeight,
    double? cwDb,
    double? cwFreqHz,
    double? cwWpm,
    bool? cwIntermittent,
    double? hetDb,
    double? hetFreqHz,
    double? rttyDb,
    double? rttyMarkHz,
    double? rttySpaceHz,
    bool? rttyIntermittent,
    double? voiceDb,
    double? voiceOffsetHz,
    bool? voiceTurnPauses,
    double? adjDb,
    double? adjOffsetHz,
    double? adjLeakDb,
    double? adjLeakOffsetHz,
    double? splatterDb,
    int? seed,
    int? seamFadeMs,
    double? peakCeiling,
    bool? enableAgc,
  }) => SsbSimConfig(
    sampleRate: sampleRate ?? this.sampleRate,
    blockSize: blockSize ?? this.blockSize,
    sideband: sideband ?? this.sideband,
    lowHz: lowHz ?? this.lowHz,
    bandwidthHz: bandwidthHz ?? this.bandwidthHz,
    noiseFloorRms: noiseFloorRms ?? this.noiseFloorRms,
    qrnDb: qrnDb ?? this.qrnDb,
    qrnRate: qrnRate ?? this.qrnRate,
    qrnSigma: qrnSigma ?? this.qrnSigma,
    qrnTauFast: qrnTauFast ?? this.qrnTauFast,
    qrnTauSlow: qrnTauSlow ?? this.qrnTauSlow,
    qrnSlowWeight: qrnSlowWeight ?? this.qrnSlowWeight,
    cwDb: cwDb ?? this.cwDb,
    cwFreqHz: cwFreqHz ?? this.cwFreqHz,
    cwWpm: cwWpm ?? this.cwWpm,
    cwIntermittent: cwIntermittent ?? this.cwIntermittent,
    hetDb: hetDb ?? this.hetDb,
    hetFreqHz: hetFreqHz ?? this.hetFreqHz,
    rttyDb: rttyDb ?? this.rttyDb,
    rttyMarkHz: rttyMarkHz ?? this.rttyMarkHz,
    rttySpaceHz: rttySpaceHz ?? this.rttySpaceHz,
    rttyIntermittent: rttyIntermittent ?? this.rttyIntermittent,
    voiceDb: voiceDb ?? this.voiceDb,
    voiceOffsetHz: voiceOffsetHz ?? this.voiceOffsetHz,
    voiceTurnPauses: voiceTurnPauses ?? this.voiceTurnPauses,
    adjDb: adjDb ?? this.adjDb,
    adjOffsetHz: adjOffsetHz ?? this.adjOffsetHz,
    adjLeakDb: adjLeakDb ?? this.adjLeakDb,
    adjLeakOffsetHz: adjLeakOffsetHz ?? this.adjLeakOffsetHz,
    splatterDb: splatterDb ?? this.splatterDb,
    seed: seed ?? this.seed,
    seamFadeMs: seamFadeMs ?? this.seamFadeMs,
    peakCeiling: peakCeiling ?? this.peakCeiling,
    enableAgc: enableAgc ?? this.enableAgc,
  );

  /// Serialised form used by the web noise-bed worker.
  Map<String, Object?> toJson() => <String, Object?>{
    'sampleRate': sampleRate,
    'blockSize': blockSize,
    'sideband': sideband.name,
    'lowHz': lowHz,
    'bandwidthHz': bandwidthHz,
    'noiseFloorRms': noiseFloorRms,
    'qrnDb': qrnDb,
    'qrnRate': qrnRate,
    'qrnSigma': qrnSigma,
    'qrnTauFast': qrnTauFast,
    'qrnTauSlow': qrnTauSlow,
    'qrnSlowWeight': qrnSlowWeight,
    'cwDb': cwDb,
    'cwFreqHz': cwFreqHz,
    'cwWpm': cwWpm,
    'cwIntermittent': cwIntermittent,
    'hetDb': hetDb,
    'hetFreqHz': hetFreqHz,
    'rttyDb': rttyDb,
    'rttyMarkHz': rttyMarkHz,
    'rttySpaceHz': rttySpaceHz,
    'rttyIntermittent': rttyIntermittent,
    'voiceDb': voiceDb,
    'voiceOffsetHz': voiceOffsetHz,
    'voiceTurnPauses': voiceTurnPauses,
    'adjDb': adjDb,
    'adjOffsetHz': adjOffsetHz,
    'adjLeakDb': adjLeakDb,
    'adjLeakOffsetHz': adjLeakOffsetHz,
    'splatterDb': splatterDb,
    'seed': seed,
    'seamFadeMs': seamFadeMs,
    'peakCeiling': peakCeiling,
    'enableAgc': enableAgc,
  };

  factory SsbSimConfig.fromJson(Map<String, dynamic> json) {
    double d(String key) => (json[key] as num).toDouble();
    int i(String key) => (json[key] as num).toInt();
    bool b(String key) => json[key] as bool;
    return SsbSimConfig(
      sampleRate: i('sampleRate'),
      blockSize: i('blockSize'),
      sideband: SsbSideband.values.firstWhere(
        (value) => value.name == json['sideband'],
        orElse: () => SsbSideband.usb,
      ),
      lowHz: d('lowHz'),
      bandwidthHz: d('bandwidthHz'),
      noiseFloorRms: d('noiseFloorRms'),
      qrnDb: d('qrnDb'),
      qrnRate: d('qrnRate'),
      qrnSigma: d('qrnSigma'),
      qrnTauFast: d('qrnTauFast'),
      qrnTauSlow: d('qrnTauSlow'),
      qrnSlowWeight: d('qrnSlowWeight'),
      cwDb: d('cwDb'),
      cwFreqHz: d('cwFreqHz'),
      cwWpm: d('cwWpm'),
      cwIntermittent: b('cwIntermittent'),
      hetDb: d('hetDb'),
      hetFreqHz: d('hetFreqHz'),
      rttyDb: d('rttyDb'),
      rttyMarkHz: d('rttyMarkHz'),
      rttySpaceHz: d('rttySpaceHz'),
      rttyIntermittent: b('rttyIntermittent'),
      voiceDb: d('voiceDb'),
      voiceOffsetHz: d('voiceOffsetHz'),
      voiceTurnPauses: b('voiceTurnPauses'),
      adjDb: d('adjDb'),
      adjOffsetHz: d('adjOffsetHz'),
      adjLeakDb: d('adjLeakDb'),
      adjLeakOffsetHz: d('adjLeakOffsetHz'),
      splatterDb: d('splatterDb'),
      seed: i('seed'),
      seamFadeMs: i('seamFadeMs'),
      peakCeiling: d('peakCeiling'),
      enableAgc: b('enableAgc'),
    );
  }
}

/// Complex-baseband HF SSB receiver noise & interference simulator.
///
/// Every signal is placed in baseband and passed through one shared 8th-order
/// Elliptic IF bandpass filter (`SsbEllipticIfFilter`), so filter skirts,
/// sferic ringing, adjacent-channel leak and splatter share the exact same
/// physical receiver response.
class SsbBasebandSimulator {
  SsbBasebandSimulator(this.config)
    : _fs = config.sampleRate,
      _rng = _GaussianRng(config.seed),
      _ifChain = SsbEllipticIfFilter(
        sampleRate: config.sampleRate,
        lowHz: config.lowHz,
        highHz: config.highHz,
      ) {
    _noiseGain = _cachedNoiseGain(config.sampleRate, config.lowHz, config.highHz);
    _noiseAmp = config.noiseFloorRms / _noiseGain;

    if (_isLayerOn(config.qrnDb) && config.qrnRate > 0) {
      _sferic = _SfericSource(
        fs: _fs,
        rate: config.qrnRate,
        seed: config.seed ^ 0x11B3,
        tauFast: config.qrnTauFast,
        tauSlow: config.qrnTauSlow,
        slowWeight: config.qrnSlowWeight,
        sigma: config.qrnSigma,
      );
      final beta = _measureSfericBeta();
      _qrnGain = beta > 0
          ? (config.noiseFloorRms * _db2lin(config.qrnDb)) / beta
          : 0.0;
    }

    if (_isLayerOn(config.hetDb)) {
      _het = _HeterodyneSource(
        fs: _fs,
        freqHz: config.hetFreqHz,
        seed: config.seed ^ 0x19E7,
      );
      _hetAmp = config.noiseFloorRms * _db2lin(config.hetDb) * math.sqrt2;
    }

    if (_isLayerOn(config.cwDb)) {
      _cw = _CwQrmSource(
        fs: _fs,
        freqHz: config.cwFreqHz,
        wpm: config.cwWpm,
        intermittent: config.cwIntermittent,
        rng: _GaussianRng(config.seed ^ 0x21D5),
      );
      _cwAmp = config.noiseFloorRms * _db2lin(config.cwDb) * math.sqrt2;
    }

    if (_isLayerOn(config.rttyDb)) {
      _rtty = _RttyQrmSource(
        fs: _fs,
        markHz: config.rttyMarkHz,
        spaceHz: config.rttySpaceHz,
        intermittent: config.rttyIntermittent,
        rng: _GaussianRng(config.seed ^ 0x31F3),
      );
      _rttyAmp = config.noiseFloorRms * _db2lin(config.rttyDb) * math.sqrt2;
    }

    final needVoice = _isLayerOn(config.voiceDb) || _isLayerOn(config.adjDb);
    if (needVoice) {
      final cal = _measureVoiceBeta();
      _voiceBeta = cal.$1;
      _voiceUnitRms = cal.$2;
    }

    if (_isLayerOn(config.voiceDb) && _voiceBeta > 0) {
      _voice = _VoiceSynthSource(
        fs: _fs,
        rng: _GaussianRng(config.seed ^ 0x41A9),
        f0: 112.0 + (_rng.nextDouble() - 0.5) * 24.0,
        turnPauses: config.voiceTurnPauses,
        maxHarmonicHz: config.highHz,
      );
      _voiceGain = config.noiseFloorRms * _db2lin(config.voiceDb) / _voiceBeta;
    }

    if (_isLayerOn(config.adjDb) && _voiceBeta > 0) {
      _adj = _VoiceSynthSource(
        fs: _fs,
        rng: _GaussianRng(config.seed ^ 0x51C7),
        f0: 125.0 + (_rng.nextDouble() - 0.5) * 30.0,
        turnPauses: config.voiceTurnPauses,
        maxHarmonicHz: config.highHz,
      );
      _adjGain = config.noiseFloorRms * _db2lin(config.adjDb) / _voiceBeta;
      _adjLeakGain = _adjGain * _db2lin(-config.adjLeakDb);
      if (_isLayerOn(config.splatterDb)) {
        _splatterAmp =
            config.noiseFloorRms * _db2lin(config.splatterDb) / _noiseGain;
      }
    }

    if (config.enableAgc) {
      _agc = _SimpleAgc(fs: _fs);
    }
  }

  final SsbSimConfig config;
  final int _fs;
  final _GaussianRng _rng;
  final SsbEllipticIfFilter _ifChain;

  late final double _noiseGain;
  late final double _noiseAmp;

  _SfericSource? _sferic;
  double _qrnGain = 0.0;

  _HeterodyneSource? _het;
  double _hetAmp = 0.0;

  _CwQrmSource? _cw;
  double _cwAmp = 0.0;

  _RttyQrmSource? _rtty;
  double _rttyAmp = 0.0;

  double _voiceBeta = 0.0;
  double _voiceUnitRms = 1.0;

  _VoiceSynthSource? _voice;
  double _voiceGain = 0.0;

  _VoiceSynthSource? _adj;
  double _adjGain = 0.0;
  double _adjLeakGain = 0.0;
  double _splatterAmp = 0.0;
  double _splEnv = 0.0;

  _SimpleAgc? _agc;

  int _sampleIndex = 0;

  /// Generates [n] post-IF audio samples into a fresh [Float64List].
  Float64List generateBlock(int n) {
    final rfRe = Float64List(n);
    final t0 = _sampleIndex;

    // 1. Complex Gaussian white noise floor: Re((amp / sqrt(2)) * (N + jN)).
    final whiteScale = _noiseAmp * math.sqrt1_2;
    for (var i = 0; i < n; i++) {
      rfRe[i] = _rng.nextGaussian() * whiteScale;
    }

    // 2. QRN: Poisson lognormal sferics with dual-pole exponential decay.
    if (_sferic != null && _qrnGain > 0) {
      _sferic!.addRealTo(rfRe, n, _qrnGain);
    }

    // 3. Heterodyne carrier beat.
    if (_het != null && _hetAmp > 0) {
      _het!.addRealTo(rfRe, n, t0, _hetAmp);
    }

    // 4. CW QRM.
    if (_cw != null && _cwAmp > 0) {
      _cw!.addRealTo(rfRe, n, t0, _cwAmp);
    }

    // 5. RTTY QRM.
    if (_rtty != null && _rttyAmp > 0) {
      _rtty!.addRealTo(rfRe, n, _rttyAmp);
    }

    // 6. Co-channel / off-frequency synthetic voice QRM.
    if (_voice != null && _voiceGain > 0) {
      final (vRe, vIm) = _voice!.process(n);
      _addPlacedReal(rfRe, vRe, vIm, config.voiceOffsetHz, t0, _voiceGain);
    }

    // 7. Adjacent-channel voice + stopband skirt leak + gated splatter.
    if (_adj != null && _adjGain > 0) {
      final (aRe, aIm) = _adj!.process(n);
      _addPlacedReal(rfRe, aRe, aIm, config.adjOffsetHz, t0, _adjGain);
      if (_adjLeakGain > 0) {
        _addPlacedReal(
          rfRe,
          aRe,
          aIm,
          config.adjLeakOffsetHz,
          t0,
          _adjLeakGain,
        );
      }
      if (_splatterAmp > 0) {
        var sumSq = 0.0;
        for (var i = 0; i < n; i++) {
          sumSq += aRe[i] * aRe[i] + aIm[i] * aIm[i];
        }
        final ar = math.sqrt(sumSq / n + 1e-20);
        _splEnv = 0.85 * _splEnv + 0.15 * ar;
        final gate = math.min(2.0, _splEnv / (_voiceUnitRms + 1e-9));
        final splScale = _splatterAmp * gate * math.sqrt1_2;
        for (var i = 0; i < n; i++) {
          rfRe[i] += _rng.nextGaussian() * splScale;
        }
      }
    }

    // 8. Real 8th-order Elliptic IF bandpass filter + product detector Re(y).
    // Since the IF filter coefficients are real, Re(H(x)) == H(Re(x)) exactly.
    _ifChain.processInPlace(rfRe, n);

    if (_agc != null) {
      _agc!.processInPlace(rfRe, n);
    }

    _sampleIndex += n;
    return rfRe;
  }

  /// Renders a seamlessly loopable 16-bit little-endian mono PCM buffer.
  Uint8List renderLoopPcm(Duration duration) {
    final loopSamples = _fs * duration.inMilliseconds ~/ 1000;
    if (loopSamples <= 0) return Uint8List(0);

    final requestedFade = math.max(1, _fs * config.seamFadeMs ~/ 1000);
    final fadeSamples = math.min(requestedFade, math.max(1, loopSamples ~/ 4));
    final totalSamples = loopSamples + fadeSamples;

    // Warm up the elliptic IF filter and envelopes (0.35 s) so sample 0 begins
    // in steady state without start-up transient.
    final warmupSamples = (_fs * 0.35).round();
    var warmed = 0;
    while (warmed < warmupSamples) {
      final take = math.min(config.blockSize, warmupSamples - warmed);
      generateBlock(take);
      warmed += take;
    }

    final raw = Float64List(totalSamples);
    var offset = 0;
    while (offset < totalSamples) {
      final take = math.min(config.blockSize, totalSamples - offset);
      final block = generateBlock(take);
      raw.setRange(offset, offset + take, block);
      offset += take;
    }

    // Equal-power seam crossfade over the final [fadeSamples].
    final loop = Float64List(loopSamples);
    for (var i = 0; i < loopSamples; i++) {
      if (i < fadeSamples) {
        final theta = (math.pi / 2.0) * i / fadeSamples;
        loop[i] =
            raw[i] * math.sin(theta) +
            raw[loopSamples + i] * math.cos(theta);
      } else {
        loop[i] = raw[i];
      }
    }

    // Smooth look-ahead peak guard: leaves 99.9% of samples untouched at unity
    // gain and smoothly lowers gain only on rare extreme crashes, preserving
    // the full -60 dB elliptic IF stopband skirts without harmonic distortion.
    _limitPeaksLookAhead(loop, config.peakCeiling, _fs);

    final bytes = Uint8List(loopSamples * 2);
    final out = ByteData.sublistView(bytes);
    for (var i = 0; i < loopSamples; i++) {
      final v = loop[i].clamp(-1.0, 1.0);
      out.setInt16(
        i * 2,
        (v * 32767.0).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
    return bytes;
  }

  /// Asynchronous, cooperatively yielding variant of [renderLoopPcm].
  ///
  /// Used when no dedicated worker is available. Instead of a fixed 1 s slice,
  /// the render watches a [Stopwatch] and yields once it has spent [budget] of
  /// main-thread time (design §2.4), so a `ScriptProcessorNode` audio callback
  /// never starves. Output bytes are identical to [renderLoopPcm].
  Future<Uint8List> renderLoopPcmAsync(
    Duration duration, {
    Duration budget = const Duration(milliseconds: 6),
    bool Function()? isAudioActive,
  }) async {
    final loopSamples = _fs * duration.inMilliseconds ~/ 1000;
    if (loopSamples <= 0) return Uint8List(0);

    final requestedFade = math.max(1, _fs * config.seamFadeMs ~/ 1000);
    final fadeSamples = math.min(requestedFade, math.max(1, loopSamples ~/ 4));
    final totalSamples = loopSamples + fadeSamples;

    final watch = Stopwatch()..start();

    // Warm up the elliptic IF filter and envelopes (0.35 s) so sample 0 begins
    // in steady state without start-up transient.
    final warmupSamples = (_fs * 0.35).round();
    var warmed = 0;
    while (warmed < warmupSamples) {
      final take = math.min(config.blockSize, warmupSamples - warmed);
      generateBlock(take);
      warmed += take;
      if (watch.elapsed >= budget) {
        await _yieldForAudio(watch, isAudioActive);
      }
    }

    final raw = Float64List(totalSamples);
    var offset = 0;
    while (offset < totalSamples) {
      final take = math.min(config.blockSize, totalSamples - offset);
      final block = generateBlock(take);
      raw.setRange(offset, offset + take, block);
      offset += take;
      if (watch.elapsed >= budget) {
        await _yieldForAudio(watch, isAudioActive);
      }
    }

    // Equal-power seam crossfade over the final [fadeSamples].
    final loop = Float64List(loopSamples);
    const chunk = 2048;
    for (var start = 0; start < loopSamples; start += chunk) {
      final end = math.min(loopSamples, start + chunk);
      for (var i = start; i < end; i++) {
        if (i < fadeSamples) {
          final theta = (math.pi / 2.0) * i / fadeSamples;
          loop[i] =
              raw[i] * math.sin(theta) +
              raw[loopSamples + i] * math.cos(theta);
        } else {
          loop[i] = raw[i];
        }
      }
      if (watch.elapsed >= budget) {
        await _yieldForAudio(watch, isAudioActive);
      }
    }

    await _limitPeaksLookAheadAsync(
      loop,
      config.peakCeiling,
      _fs,
      watch: watch,
      budget: budget,
      isAudioActive: isAudioActive,
    );

    final bytes = Uint8List(loopSamples * 2);
    final out = ByteData.sublistView(bytes);
    for (var start = 0; start < loopSamples; start += chunk) {
      final end = math.min(loopSamples, start + chunk);
      for (var i = start; i < end; i++) {
        final v = loop[i].clamp(-1.0, 1.0);
        out.setInt16(
          i * 2,
          (v * 32767.0).round().clamp(-32768, 32767),
          Endian.little,
        );
      }
      if (watch.elapsed >= budget) {
        await _yieldForAudio(watch, isAudioActive);
      }
    }
    return bytes;
  }

  /// Yields and restarts the budget. While a voice is playing the event loop is
  /// given a real gap so the audio callback gets a scheduling slot even on the
  /// single-threaded SoLoud backend.
  static Future<void> _yieldForAudio(
    Stopwatch watch,
    bool Function()? isAudioActive,
  ) async {
    watch.stop();
    final busy = isAudioActive?.call() ?? false;
    await Future<void>.delayed(
      busy ? const Duration(milliseconds: 12) : Duration.zero,
    );
    watch
      ..reset()
      ..start();
  }

  /// Places an analytic voice `v = vRe + j*vIm` at RF offset [fOffHz] and adds
  /// the real part `Re(v * exp(j*2*pi*fOff*t))` (USB) or
  /// `Re(conj(v) * exp(-j*2*pi*fOff*t))` (LSB) into [dst].
  void _addPlacedReal(
    Float64List dst,
    Float64List vRe,
    Float64List vIm,
    double fOffHz,
    int t0,
    double gain,
  ) {
    final n = dst.length;
    final omega = _twoPi * fOffHz / _fs;
    var theta = (omega * t0) % _twoPi;
    var cosT = math.cos(theta);
    var sinT = math.sin(theta);
    final dCos = math.cos(omega);
    final dSin = math.sin(omega);

    for (var i = 0; i < n; i++) {
      dst[i] += gain * (vRe[i] * cosT - vIm[i] * sinT);
      final nextCos = cosT * dCos - sinT * dSin;
      final nextSin = sinT * dCos + cosT * dSin;
      cosT = nextCos;
      sinT = nextSin;
    }
  }

  double _measureSfericBeta() {
    final key = _sfericBetaKey(
      _fs,
      config.lowHz,
      config.highHz,
      qrnRate: config.qrnRate,
      qrnTauFast: config.qrnTauFast,
      qrnTauSlow: config.qrnTauSlow,
      qrnSlowWeight: config.qrnSlowWeight,
      qrnSigma: config.qrnSigma,
    );
    final cached = _sfericBetaCache[key];
    if (cached != null) {
      return cached;
    }
    final preset = _calibrationPresetsEnabled ? _sfericBetaPresets[key] : null;
    if (preset != null) {
      _sfericBetaCache[key] = preset;
      return preset;
    }

    final chain = _ifChain.clone();
    final src = _SfericSource(
      fs: _fs,
      rate: config.qrnRate,
      // Fixed calibration seed: the measured gain is a property of the
      // source parameters, not of the session, so every session can share it.
      seed: _sfericCalibrationSeed,
      tauFast: config.qrnTauFast,
      tauSlow: config.qrnTauSlow,
      slowWeight: config.qrnSlowWeight,
      sigma: config.qrnSigma,
    );
    const seconds = 6.0;
    final blocks = (seconds * _fs / config.blockSize).round();
    final buf = Float64List(config.blockSize);
    var totalSq = 0.0;
    var count = 0;
    for (var b = 0; b < blocks; b++) {
      buf.fillRange(0, config.blockSize, 0.0);
      src.addRealTo(buf, config.blockSize, 1.0);
      chain.processInPlace(buf, config.blockSize);
      for (var i = 0; i < config.blockSize; i++) {
        totalSq += buf[i] * buf[i];
      }
      count += config.blockSize;
    }
    final beta = count > 0 ? math.sqrt(totalSq / count) : 1.0;
    _sfericBetaCache[key] = beta;
    return beta;
  }

  (double, double) _measureVoiceBeta() {
    final key =
        '$_fs|${config.lowHz.toStringAsFixed(2)}|'
        '${config.highHz.toStringAsFixed(2)}';
    final cached = _voiceBetaCache[key];
    if (cached != null) {
      return cached;
    }
    final preset = _calibrationPresetsEnabled ? _voiceBetaPresets[key] : null;
    if (preset != null) {
      _voiceBetaCache[key] = preset;
      return preset;
    }

    final chain = _ifChain.clone();
    final vs = _VoiceSynthSource(
      fs: _fs,
      // Fixed calibration seed, shared by every session with this passband.
      rng: _GaussianRng(_voiceCalibrationSeed),
      f0: 115.0,
      turnPauses: false,
      maxHarmonicHz: config.highHz,
    );
    const seconds = 2.5;
    final blocks = (seconds * _fs / config.blockSize).round();
    final rf = Float64List(config.blockSize);
    var totalSq = 0.0;
    var unitSq = 0.0;
    var count = 0;
    var t0 = 0;
    for (var b = 0; b < blocks; b++) {
      final (vRe, vIm) = vs.process(config.blockSize);
      for (var i = 0; i < config.blockSize; i++) {
        unitSq += vRe[i] * vRe[i] + vIm[i] * vIm[i];
      }
      rf.fillRange(0, config.blockSize, 0.0);
      _addPlacedReal(rf, vRe, vIm, 1000.0, t0, 1.0);
      chain.processInPlace(rf, config.blockSize);
      for (var i = 0; i < config.blockSize; i++) {
        totalSq += rf[i] * rf[i];
      }
      count += config.blockSize;
      t0 += config.blockSize;
    }
    final result = (
      count > 0 ? math.sqrt(totalSq / count) : 1.0,
      count > 0 ? math.sqrt(unitSq / count) : 1.0,
    );
    _voiceBetaCache[key] = result;
    return result;
  }
}

const int _sfericCalibrationSeed = 0x6F11;
const int _voiceCalibrationSeed = 0x8D06;

/// Standard production passband: 24 kHz, 300–2700 Hz elliptic IF.
const String _standardPassbandKey = '24000|300.00|2700.00';

String _sfericBetaKey(
  int fs,
  double lo,
  double hi, {
  required double qrnRate,
  required double qrnTauFast,
  required double qrnTauSlow,
  required double qrnSlowWeight,
  required double qrnSigma,
}) =>
    '$fs|${lo.toStringAsFixed(2)}|${hi.toStringAsFixed(2)}|'
    '${qrnRate.toStringAsFixed(4)}|'
    '${qrnTauFast.toStringAsFixed(6)}|'
    '${qrnTauSlow.toStringAsFixed(6)}|'
    '${qrnSlowWeight.toStringAsFixed(4)}|'
    '${qrnSigma.toStringAsFixed(4)}';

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
  final hasQrn = _isLayerOn(config.qrnDb) && config.qrnRate > 0;
  return <String, double>{
    'noiseGain': simulator._noiseGain,
    'sfericBeta': hasQrn ? simulator._measureSfericBeta() : 0.0,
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

  final chain = SsbEllipticIfFilter(sampleRate: fs, lowHz: lo, highHz: hi);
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

// ---------------------------------------------------------------------------
// Deterministic Gaussian / Poisson RNG
// ---------------------------------------------------------------------------

class _GaussianRng {
  _GaussianRng(int seed) : _random = math.Random(seed);

  final math.Random _random;
  bool _hasSpare = false;
  double _spare = 0.0;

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
  _SfericSource({
    required this.fs,
    required this.rate,
    required int seed,
    this.tauFast = 0.0022,
    this.tauSlow = 0.010,
    this.slowWeight = 0.35,
    this.sigma = 1.45,
  }) : _p1 = math.exp(-1.0 / (tauFast * fs)),
       _p2 = math.exp(-1.0 / (tauSlow * fs)),
       _rng = _GaussianRng(seed);

  final int fs;
  final double rate;
  final double tauFast;
  final double tauSlow;
  final double slowWeight;
  final double sigma;

  final double _p1;
  final double _p2;
  final _GaussianRng _rng;

  double _y1 = 0.0;
  double _y2 = 0.0;

  void addRealTo(Float64List dst, int n, double gain) {
    final k = _rng.nextPoisson(rate * n / fs);
    Float64List? imp;
    if (k > 0) {
      imp = Float64List(n);
      for (var m = 0; m < k; m++) {
        final idx = _rng.nextInt(n);
        // Heavy-tailed lognormal amplitude matching ssb_noise_sim.py (sigma=1.45),
        // with only a safety guard against extreme float outliers.
        final amp = math.min(180.0, math.exp(_rng.nextGaussian() * sigma));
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
  _HeterodyneSource({
    required this.fs,
    required this.freqHz,
    required int seed,
  }) : _phase0 = math.Random(seed).nextDouble() * _twoPi;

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
// QRM: Morse CW (4 ms raised-exponential keying edges)
// ---------------------------------------------------------------------------

class _CwQrmSource {
  _CwQrmSource({
    required this.fs,
    required this.freqHz,
    required this.rng,
    this.wpm = 22.0,
    this.intermittent = true,
  }) : _dit = 1.2 / wpm,
       _edgeDecay = math.exp(-1.0 / (0.004 * fs)),
       _phase0 = rng.nextDouble() * _twoPi {
    if (intermittent) {
      _burstActive = rng.nextDouble() < 0.5;
      _burstLeft = _burstActive ? rng.uniform(1.8, 4.2) : rng.uniform(1.5, 4.5);
    }
  }

  final int fs;
  final double freqHz;
  final double wpm;
  final bool intermittent;
  final _GaussianRng rng;

  final double _dit;
  final double _edgeDecay;
  final double _phase0;

  double _env = 0.0;
  double _timer = 0.0;
  bool _on = false;
  double _amp = 1.0;

  bool _burstActive = true;
  double _burstLeft = 1e9;

  static const List<int> _markChoices = <int>[1, 3];
  static const List<int> _gapChoices = <int>[1, 3, 7];

  void addRealTo(Float64List dst, int n, int t0, double amp) {
    final dt = n / fs;
    if (intermittent) {
      _burstLeft -= dt;
      if (_burstLeft <= 0) {
        _burstActive = !_burstActive;
        _burstLeft = _burstActive
            ? rng.uniform(2.0, 5.0)
            : rng.uniform(2.5, 6.5);
        if (!_burstActive) {
          _on = false;
          _timer = 0.0;
        }
      }
    }

    if (_burstActive) {
      if (_timer <= 0.0) {
        _on = !_on;
        if (_on) {
          _amp = rng.uniform(0.55, 1.0);
          _timer = _dit * _markChoices[rng.nextInt(_markChoices.length)];
        } else {
          _timer = _dit * _gapChoices[rng.nextInt(_gapChoices.length)];
        }
      }
      _timer -= dt;
    }

    final target = (_burstActive && _on) ? _amp : 0.0;
    var env = _env;
    final k = _edgeDecay;
    final omega = _twoPi * freqHz / fs;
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
}

// ---------------------------------------------------------------------------
// QRM: RTTY (45.45 baud continuous-phase 2-FSK)
// ---------------------------------------------------------------------------

class _RttyQrmSource {
  _RttyQrmSource({
    required this.fs,
    required this.rng,
    this.markHz = 2125.0,
    this.spaceHz = 2295.0,
    this.baud = 45.45,
    this.intermittent = true,
  }) : _sps = fs / baud,
       _freq = markHz,
       _edgeDecay = math.exp(-1.0 / (0.012 * fs)) {
    if (intermittent) {
      _burstActive = rng.nextDouble() < 0.45;
      _burstLeft = _burstActive ? rng.uniform(1.5, 3.5) : rng.uniform(2.0, 5.5);
    }
  }

  final int fs;
  final _GaussianRng rng;
  final double markHz;
  final double spaceHz;
  final double baud;
  final bool intermittent;

  final double _sps;
  final double _edgeDecay;

  double _left = 0.0;
  double _freq;
  double _phase = 0.0;
  double _env = 0.0;
  bool _burstActive = true;
  double _burstLeft = 1e9;

  void addRealTo(Float64List dst, int n, double amp) {
    if (intermittent) {
      _burstLeft -= n / fs;
      if (_burstLeft <= 0) {
        _burstActive = !_burstActive;
        _burstLeft = _burstActive
            ? rng.uniform(1.8, 4.2)
            : rng.uniform(3.5, 7.5);
      }
    }

    final targetEnv = _burstActive ? 1.0 : 0.0;
    final step = _twoPi / fs;
    var env = _env;
    var left = _left;
    var freq = _freq;
    var phase = _phase;
    var cosP = math.cos(phase);
    var sinP = math.sin(phase);
    var dCos = math.cos(step * freq);
    var dSin = math.sin(step * freq);

    for (var i = 0; i < n; i++) {
      if (left <= 0.0) {
        left += _sps;
        freq = rng.nextDouble() < 0.5 ? markHz : spaceHz;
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
}

// ---------------------------------------------------------------------------
// Synthetic Analytic Formant Voice (Co-channel & Adjacent-channel SSB QRM)
// ---------------------------------------------------------------------------

class _VoiceSynthSource {
  _VoiceSynthSource({
    required this.fs,
    required this.rng,
    this.f0 = 115.0,
    this.turnPauses = true,
    this.maxHarmonicHz = double.infinity,
  }) : _f0Cur = f0,
       _f0Target = f0 {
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
    <double>[730.0, 1090.0, 2440.0], // a
    <double>[530.0, 1840.0, 2480.0], // e
    <double>[270.0, 2290.0, 3010.0], // i
    <double>[570.0, 840.0, 2410.0], // o
    <double>[300.0, 870.0, 2240.0], // u
  ];
  static const List<double> _qs = <double>[9.0, 11.0, 13.0];
  static const List<double> _gains = <double>[1.0, 0.70, 0.45];
  static const List<double> _burstFreqs = <double>[1800.0, 2200.0, 2600.0];

  final int fs;
  final _GaussianRng rng;
  final double f0;
  final bool turnPauses;

  /// Harmonics above this frequency are cut by the 8th-order IF filter's
  /// >60 dB stopband anyway, so rendering them only burns CPU.
  final double maxHarmonicHz;

  double _f0Cur;
  double _f0Target;
  late final Float64List _hamp;
  late final Float64List _phRe;
  late final Float64List _phIm;

  late final List<double> _form;
  late List<double> _targetForm;
  double _formLeft = 0.0;
  late final List<Float64List> _ziRe;
  late final List<Float64List> _ziIm;

  double _env = 0.0;
  bool _on = false;
  double _segLeft = 0.0;
  int _syllablesInTurn = 0;
  double _amp = 1.0;
  double _burstLeft = 0.0;
  late final Float64List _burstPhase;

  (Float64List, Float64List) process(int n) {
    final dt = n / fs;

    // 1. Syllable & natural over/turn state machine.
    if (_segLeft <= 0.0) {
      if (_on) {
        _on = false;
        _syllablesInTurn++;
        if (turnPauses && _syllablesInTurn >= 4 + rng.nextInt(7)) {
          _syllablesInTurn = 0;
          _segLeft = rng.uniform(0.75, 2.2);
        } else {
          _segLeft = rng.uniform(0.05, 0.16);
        }
      } else {
        _on = true;
        _segLeft = rng.uniform(0.10, 0.32);
        _amp = rng.uniform(0.45, 1.0);
        _f0Target = f0 * rng.uniform(0.85, 1.15);
        _burstLeft = 0.04;
      }
    }
    _segLeft -= dt;

    final target = _on ? _amp : 0.0;
    final tau = target > _env ? 0.025 : 0.050;
    final kk = math.exp(-1.0 / (tau * fs));
    final envBuf = Float64List(n);
    var env = _env;
    for (var i = 0; i < n; i++) {
      env = target + (env - target) * kk;
      envBuf[i] = env;
    }
    _env = env;

    // 2. Analytic harmonic glottal source via fast complex phasor recurrence.
    _f0Cur += (_f0Target - _f0Cur) * 0.05;
    final srcRe = Float64List(n);
    final srcIm = Float64List(n);
    final baseOmega = _twoPi * _f0Cur / fs;
    final harmonicLimit = maxHarmonicHz.isFinite
        ? (maxHarmonicHz / _f0Cur).floor().clamp(1, _nh)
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

    // 3. Three parallel analytic peaking formant resonators (scipy iirpeak).
    if (_formLeft <= 0.0) {
      _targetForm = List<double>.of(_vowels[rng.nextInt(_vowels.length)]);
      _formLeft = rng.uniform(0.12, 0.30);
    }
    _formLeft -= dt;
    for (var i = 0; i < 3; i++) {
      _form[i] += (_targetForm[i] - _form[i]) * 0.25;
    }

    final outRe = Float64List(n);
    final outIm = Float64List(n);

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
        outRe[i] += gain * yr;

        final xi = srcIm[i];
        final yi = b0 * xi + z1Im;
        z1Im = -a1 * yi + z2Im;
        z2Im = b2 * xi - a2 * yi;
        outIm[i] += gain * yi;
      }

      zRe[0] = z1Re;
      zRe[1] = z2Re;
      zIm[0] = z1Im;
      zIm[1] = z2Im;
    }

    for (var i = 0; i < n; i++) {
      final e = envBuf[i];
      outRe[i] *= e;
      outIm[i] *= e;
    }

    // 4. Short analytic fricative onset burst (1.8 / 2.2 / 2.6 kHz).
    if (_burstLeft > 0.0) {
      final nb = math.min(n, (_burstLeft * fs).round());
      if (nb > 0) {
        for (var b = 0; b < 3; b++) {
          final w = _twoPi * _burstFreqs[b] / fs;
          final p0 = _burstPhase[b];
          for (var i = 0; i < nb; i++) {
            final ph = w * i + p0;
            final e = 0.05 * envBuf[i];
            outRe[i] += e * math.cos(ph);
            outIm[i] += e * math.sin(ph);
          }
          _burstPhase[b] = (p0 + w * nb) % _twoPi;
        }
      }
      _burstLeft -= dt;
    }

    return (outRe, outIm);
  }
}

// ---------------------------------------------------------------------------
// Optional Audio AGC (mirrors ssb_noise_sim.py AGC)
// ---------------------------------------------------------------------------

class _SimpleAgc {
  _SimpleAgc({
    required this.fs,
    double targetDb = -18.0,
    double maxGainDb = 30.0,
  }) : _target = _db2lin(targetDb),
       _maxGain = _db2lin(maxGainDb);

  static const double _attack = 0.005;
  static const double _release = 0.30;

  final int fs;
  final double _target;
  final double _maxGain;

  double _env = 1e-4;
  double _gain = 1.0;

  void processInPlace(Float64List buf, int n) {
    final dt = n / fs;
    var sumSq = 0.0;
    for (var i = 0; i < n; i++) {
      sumSq += buf[i] * buf[i];
    }
    final r = math.sqrt(sumSq / n + 1e-20);
    final tau = r > _env ? _attack : _release;
    final a = 1.0 - math.exp(-dt / tau);
    _env += (r - _env) * a;
    final g = (_target / (_env + 1e-9)).clamp(1.0 / _maxGain, _maxGain);
    _gain += (g - _gain) * 0.25;

    var peak = 0.0;
    for (var i = 0; i < n; i++) {
      final v = buf[i] * _gain;
      buf[i] = v;
      final mag = v.abs();
      if (mag > peak) peak = mag;
    }
    if (peak > 0.98) {
      for (var i = 0; i < n; i++) {
        buf[i] = _tanh(buf[i]);
      }
    }
  }
}

void _limitPeaksLookAhead(Float64List samples, double ceiling, int sampleRate) {
  final count = samples.length;
  if (count == 0) return;

  final desiredGain = Float64List(count);
  var needsLimiting = false;
  for (var i = 0; i < count; i++) {
    final mag = samples[i].abs();
    if (mag > ceiling) {
      desiredGain[i] = ceiling / mag;
      needsLimiting = true;
    } else {
      desiredGain[i] = 1.0;
    }
  }
  if (!needsLimiting) return;

  final lookAhead = math.max(1, sampleRate * 5 ~/ 1000);
  final windowGain = Float64List(count);
  final deque = Int32List(count);
  var head = 0;
  var tail = 0;
  for (var i = count - 1; i >= 0; i--) {
    while (head < tail && deque[head] > i + lookAhead) {
      head++;
    }
    final g = desiredGain[i];
    while (tail > head && desiredGain[deque[tail - 1]] >= g) {
      tail--;
    }
    deque[tail++] = i;
    windowGain[i] = desiredGain[deque[head]];
  }

  final release = math.exp(-1.0 / (0.06 * sampleRate));
  var gain = 1.0;
  for (var i = 0; i < count; i++) {
    final target = windowGain[i];
    if (target < gain) {
      gain = target;
    } else {
      gain = target + (gain - target) * release;
    }
    samples[i] *= gain;
  }
}

double _tanh(double x) {
  if (x > 10) return 1.0;
  if (x < -10) return -1.0;
  final e2x = math.exp(2.0 * x);
  return (e2x - 1.0) / (e2x + 1.0);
}

/// Time-budgeted, byte-identical variant of [_limitPeaksLookAhead].
Future<void> _limitPeaksLookAheadAsync(
  Float64List samples,
  double ceiling,
  int sampleRate, {
  required Stopwatch watch,
  required Duration budget,
  bool Function()? isAudioActive,
}) async {
  final count = samples.length;
  if (count == 0) return;

  const chunk = 16384;
  final desiredGain = Float64List(count);
  var needsLimiting = false;
  for (var start = 0; start < count; start += chunk) {
    final end = math.min(count, start + chunk);
    for (var i = start; i < end; i++) {
      final mag = samples[i].abs();
      if (mag > ceiling) {
        desiredGain[i] = ceiling / mag;
        needsLimiting = true;
      } else {
        desiredGain[i] = 1.0;
      }
    }
    if (watch.elapsed >= budget) {
      await SsbBasebandSimulator._yieldForAudio(watch, isAudioActive);
    }
  }
  if (!needsLimiting) return;

  final lookAhead = math.max(1, sampleRate * 5 ~/ 1000);
  final windowGain = Float64List(count);
  final deque = Int32List(count);
  var head = 0;
  var tail = 0;
  for (var i = count - 1; i >= 0; i--) {
    while (head < tail && deque[head] > i + lookAhead) {
      head++;
    }
    final g = desiredGain[i];
    while (tail > head && desiredGain[deque[tail - 1]] >= g) {
      tail--;
    }
    deque[tail++] = i;
    windowGain[i] = desiredGain[deque[head]];
    if ((count - i) % chunk == 0 && watch.elapsed >= budget) {
      await SsbBasebandSimulator._yieldForAudio(watch, isAudioActive);
    }
  }

  final release = math.exp(-1.0 / (0.06 * sampleRate));
  var gain = 1.0;
  for (var start = 0; start < count; start += chunk) {
    final end = math.min(count, start + chunk);
    for (var i = start; i < end; i++) {
      final target = windowGain[i];
      if (target < gain) {
        gain = target;
      } else {
        gain = target + (gain - target) * release;
      }
      samples[i] *= gain;
    }
    if (watch.elapsed >= budget) {
      await SsbBasebandSimulator._yieldForAudio(watch, isAudioActive);
    }
  }
}
