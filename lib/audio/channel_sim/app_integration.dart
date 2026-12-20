import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';
import 'package:ssb_runner/audio/ssb_if_filter.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved_types.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

part 'app_integration_chain.dart';

/// Processing switches of one incoming-clip pass.
class SsbIncomingOptions {
  const new({this.normalize = true, this.applySignalPlan = true});

  /// Level-normalise the clip and re-normalise it after the IF filter.
  ///
  /// False for pre-levelled pile-up mixes.
  final bool normalize;

  /// Apply the per-station carrier offset, TX processor, strength spread and
  /// QSB envelope.
  ///
  /// False when each station already carries its own frequency offset,
  /// strength and QSB envelope (as in pile-up mode).
  final bool applySignalPlan;
}

/// Session-level SSB receiver channel combining:
///
/// 1. A complex-baseband + 8th-order Elliptic IF (300–2700 Hz) receiver noise
///    and interference bed ([SsbBasebandSimulator]), calibrated so the steady
///    white-noise floor sits exactly at the difficulty's target SNR;
/// 2. An authentic incoming-signal chain that puts every remote contest station
///    through the **exact same 8th-order Elliptic 300–2700 Hz IF filter**, plus
///    gentle HF speech processing, subtle per-station carrier offset, smooth
///    ionospheric QSB, and calibrated in-signal passband noise.
///
/// Every parameter is read from [AudioTrainingProfile.resolved], so official
/// presets and custom profiles share one execution path.
///
/// Operator audio (`isMyAudio: true`) never passes through this session.
class SsbChannelSession {
  new(
    this.profile, {
    SsbSimConfig? simConfig,
    this.bedDuration = defaultBedDuration,
    int? randomStreamVersion,
  }) : resolved = profile.resolved,
       simConfig = simConfig ?? simConfigFor(profile),
       _stationRandom = math.Random(profile.audioSeed ^ 0x51A1),
       // Current streams derive an independent strength stream from the same
       // seed; the legacy layout shares one stream for offset and strength.
       _gainRandom =
           (randomStreamVersion ?? profile.resolved.randomStreamVersion) >= 2
           ? math.Random(profile.audioSeed ^ 0x51A1 ^ 0x2D5B)
           : null,
       _noiseRandom = SessionRandom(profile.audioSeed),
       _ifFilter = SsbEllipticIfFilter(
         passband: SsbIfPassband(
           sampleRate: (simConfig ?? simConfigFor(profile)).sampleRate,
           lowHz: (simConfig ?? simConfigFor(profile)).receiver.passband.lowHz,
           highHz: (simConfig ?? simConfigFor(profile)).highHz,
         ),
       ),
       _noiseShaper = profile.resolved.noise.clip.enabled
           ? SsbNoiseShaper(
               sampleRate: (simConfig ?? simConfigFor(profile)).sampleRate,
             )
           : null {
    final clip = resolved.noise.clip;
    _inSignalNoiseScale = _noiseShaper == null
        ? 0.0
        : referenceSpeechRms *
              math.pow(10.0, -clip.relativeDb / 20.0).toDouble() /
              _noiseShaper.inBandWhiteRms;
  }

  /// Default looping bed duration: 30 s avoids audible repetition during a run
  /// while rendering in ~150 ms.
  static const Duration defaultBedDuration = Duration(seconds: 30);

  static const double _outputPeakCeiling = 0.891; // -1 dBFS

  final AudioTrainingProfile profile;

  /// Immutable parameters of this session, resolved once at construction.
  final ResolvedDifficulty resolved;
  final SsbSimConfig simConfig;
  final Duration bedDuration;

  final math.Random _stationRandom;
  final math.Random? _gainRandom;
  final SessionRandom _noiseRandom;
  final SsbEllipticIfFilter _ifFilter;
  final SsbNoiseShaper? _noiseShaper;
  late final double _inSignalNoiseScale;

  Uint8List? _cachedBed;
  double? _cachedBedRms;
  double _qsbPhase = 0;

  /// Whether this session needs a rendered environment bed at all.
  bool get needsBed => resolved.noise.environment.active;

  /// Builds the simulator config from the resolved difficulty.
  ///
  /// Disabled layers are written explicitly as [ssbLayerOffDb] so the worker
  /// never re-enables them through a default value, while the random carrier
  /// placement plan is always derived from the seed and never reshuffled when
  /// a source is toggled.
  static SsbSimConfig simConfigFor(AudioTrainingProfile profile) =>
      simConfigForResolved(profile.resolved, profile.audioSeed);

  static SsbSimConfig simConfigForResolved(
    ResolvedDifficulty resolved,
    int seed,
  ) {
    final placement = _carrierPlacement(seed);
    final env = resolved.environment;
    final qrn = env.qrn;
    final qrm = env.qrm;
    final adjacent = env.adjacent;
    return SsbSimConfig(
      receiver: SsbReceiverConfig(
        session: SsbSessionConfig(seed: seed),
        // noiseFloorRms stays at noiseBedReferenceRms (0.12): the calibration
        // reference is preserved even when the hiss itself is disabled.
        passband: SsbPassbandConfig(hissEnabled: resolved.noise.hissEnabled),
        randomStreamVersion: resolved.randomStreamVersion,
      ),
      qrn: SsbQrnConfig(
        sferic: SsbSfericConfig(
          db: qrn?.db ?? ssbLayerOffDb,
          rate: qrn?.rate ?? 0,
        ),
      ),
      qrm: SsbQrmConfig(
        cw: SsbCwQrmConfig(
          db: qrm.cwDb ?? ssbLayerOffDb,
          freqHz: placement.cw,
          wpm: placement.wpm,
        ),
        heterodyne: SsbHeterodyneConfig(
          db: qrm.beatWhistleDb ?? ssbLayerOffDb,
          freqHz: placement.het,
        ),
        rtty: SsbRttyQrmConfig(db: qrm.rttyDb ?? ssbLayerOffDb),
        voice: SsbVoiceQrmConfig(
          db: qrm.offsetSpeechDb ?? ssbLayerOffDb,
          offsetHz: placement.voice,
        ),
      ),
      output: SsbOutputConfig(
        adjacent: SsbAdjacentQrmConfig(
          db: adjacent?.stationDb ?? ssbLayerOffDb,
          offsetHz: placement.adj,
          leakDb: adjacent?.leakDb,
          leakOffsetHz: placement.leak,
        ),
        guard: SsbOutputGuardConfig(
          splatterDb: adjacent?.splatterDb ?? ssbLayerOffDb,
        ),
      ),
    );
  }

  /// Random carrier placement of one session, shared by every QRM layer.
  static ({
    double het,
    double cw,
    double wpm,
    double voice,
    double adj,
    double leak,
  })
  _carrierPlacement(int seed) {
    final rng = math.Random(seed ^ 0x7F4A);
    final het = 780.0 + rng.nextDouble() * 540.0;
    var cw = 580.0 + rng.nextDouble() * 240.0;
    if ((cw - het).abs() < 120.0) {
      cw = het > 1000.0 ? het - 220.0 : het + 220.0;
    }
    final wpm = 19.0 + rng.nextDouble() * 6.0;
    final sign = rng.nextBool() ? 1.0 : -1.0;
    final voice = sign * (135.0 + rng.nextDouble() * 85.0);
    final adj = 3800.0 + rng.nextDouble() * 550.0;
    final leak = 360.0 + rng.nextDouble() * 140.0;
    return (het: het, cw: cw, wpm: wpm, voice: voice, adj: adj, leak: leak);
  }

  /// Renders (and caches) one seamless loop of the receiver bed, 24 kHz PCM16.
  ///
  /// Empty when every environment source (hiss, QRN, QRM, adjacent) is off:
  /// callers bypass the bed render, prewarm and first-question wait.
  Uint8List bedPcm() {
    if (!needsBed) return Uint8List(0);
    return _cachedBed ??= SsbBasebandSimulator(simConfig)
        .renderLoopPcm(bedDuration);
  }

  /// Calibrated playback gain for the receiver bed.
  ///
  /// - In Run and S&P modes, the gain is the reference budget derived from the
  ///   both-sources-on SNR model and scales linearly with `profile.volume`.
  /// - In Pile-up mode, the gain is calibrated against the actual measured RMS
  ///   of [bedPcm] so the weakest competitor keeps its configured
  ///   competitor SNR margin. When the white-noise floor
  ///   is off (intermittent-only bed) the gain is capped so a crash after a
  ///   long silence is never amplified abnormally.
  double resolvedBedVolume() {
    if (!needsBed) return 0;
    if (resolved.pileup == null) return resolvedBedVolumeWith(0);
    final measured = _cachedBedRms ??= pcmRms(bedPcm());
    return resolvedBedVolumeWith(measured);
  }

  /// Same calibration as [resolvedBedVolume], but using an RMS measured
  /// elsewhere (the worker or isolate that rendered the bed), so the UI thread
  /// never scans the 1.44 MB buffer again.
  double resolvedBedVolumeWith(double measuredRms) {
    if (!needsBed) return 0;
    final pileup = resolved.pileup;
    if (pileup != null) {
      if (measuredRms <= 0) return 0;
      final target = pileup.mix.desiredBedRms(referenceSpeechRms);
      var gain = target / measuredRms;
      if (!resolved.noise.hissEnabled) {
        gain = math.min(gain, DifficultyMapping.intermittentGainCeiling);
      }
      return gain * profile.volume;
    }
    return profile.bedVolume *
        (noiseBedReferenceRms / simConfig.receiver.passband.noiseFloorRms);
  }

  /// Full receive chain for one incoming contest transmission.
  ///
  /// Pass [SsbIncomingOptions] with `normalize: false` for pre-levelled pile-up
  /// mixes, and `applySignalPlan: false` when each station already carries its
  /// own frequency offset, strength, and QSB envelope (as in pile-up mode).
  Uint8List processIncoming(
    Uint8List pcm, {
    required double sessionSeconds,
    SsbIncomingOptions options = const SsbIncomingOptions(),
  }) {
    if (pcm.isEmpty) return pcm;
    final samples = _filteredSamples(_prepareClip(pcm, options), options);
    if (samples.isEmpty) return Uint8List(0);
    return _renderClip(samples, options);
  }

  double _nextCarrierOffsetHz() {
    final maxOffsetHz = resolved.station.carrierOffsetMaxHz;
    if (maxOffsetHz <= 0) return 0;
    return (_stationRandom.nextDouble() * 2.0 - 1.0) * maxOffsetHz;
  }

  double _nextStationGain() {
    final station = resolved.station;
    if (!station.hasGainVariation) return 1;
    final rng = _gainRandom ?? _stationRandom;
    final db =
        station.gainMinDb +
        rng.nextDouble() * (station.gainMaxDb - station.gainMinDb);
    return math.pow(10.0, db / 20.0).toDouble();
  }
}
