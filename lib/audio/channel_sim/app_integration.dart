import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';
import 'package:ssb_runner/audio/ssb_if_filter.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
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
/// Operator audio (`isMyAudio: true`) never passes through this session.
class SsbChannelSession {
  new(
    this.profile, {
    SsbSimConfig? simConfig,
    this.bedDuration = defaultBedDuration,
  }) : simConfig = simConfig ?? simConfigFor(profile),
       _stationRandom = math.Random(profile.audioSeed ^ 0x51A1),
       _noiseRandom = SessionRandom(profile.audioSeed),
       _ifFilter = SsbEllipticIfFilter(
         passband: SsbIfPassband(
           sampleRate: (simConfig ?? simConfigFor(profile)).sampleRate,
           lowHz: (simConfig ?? simConfigFor(profile)).receiver.passband.lowHz,
           highHz: (simConfig ?? simConfigFor(profile)).highHz,
         ),
       ),
       _noiseShaper = profile.snrNoiseDb <= 0
           ? null
           : SsbNoiseShaper(
               sampleRate: (simConfig ?? simConfigFor(profile)).sampleRate,
             ) {
    _inSignalNoiseScale = _noiseShaper == null
        ? 0.0
        : referenceSpeechRms *
              math.pow(10.0, -profile.snrNoiseDb / 20.0).toDouble() /
              _noiseShaper.inBandWhiteRms;
  }

  /// Default looping bed duration: 30 s avoids audible repetition during a run
  /// while rendering in ~150 ms.
  static const Duration defaultBedDuration = Duration(seconds: 30);

  static const double _outputPeakCeiling = 0.891; // -1 dBFS

  final AudioTrainingProfile profile;
  final SsbSimConfig simConfig;
  final Duration bedDuration;

  final math.Random _stationRandom;
  final SessionRandom _noiseRandom;
  final SsbEllipticIfFilter _ifFilter;
  final SsbNoiseShaper? _noiseShaper;
  late final double _inSignalNoiseScale;

  Uint8List? _cachedBed;
  double? _cachedBedRms;
  double _qsbPhase = 0;

  /// Builds the difficulty-calibrated complex-baseband simulator config.
  ///
  /// Interference levels are tuned relative to both the calibrated noise floor
  /// and each difficulty's [TrainingDifficulty.targetSnrDb] so the band feels
  /// genuinely alive while keeping contest callsigns reliably copyable:
  /// - Beginner: clean elliptic band noise + light atmospheric crackle only.
  /// - Standard: active 20m contest band (QRN, subtle heterodyne, intermittent
  ///   CW bleed, faint off-frequency chatter, adjacent-channel splatter).
  /// - Advanced: crowded 40m nighttime contest band (stronger QRN, heterodyne,
  ///   CW, intermittent RTTY, off-frequency voice QRM & heavy adjacent splatter).
  static SsbSimConfig simConfigFor(AudioTrainingProfile profile) =>
      switch (profile.difficulty) {
        TrainingDifficulty.beginner => _beginnerConfig(profile.audioSeed),
        TrainingDifficulty.standard => _standardConfig(profile.audioSeed),
        TrainingDifficulty.advanced => _advancedConfig(profile.audioSeed),
      };

  static SsbSimConfig _beginnerConfig(int seed) => SsbSimConfig(
    receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: seed)),
    qrn: const SsbQrnConfig(sferic: SsbSfericConfig(db: -6, rate: 1.5)),
  );

  static SsbSimConfig _standardConfig(int seed) {
    final (:het, :cw, :wpm, :voice, :adj, :leak) = _carrierPlacement(seed);
    return SsbSimConfig(
      receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: seed)),
      qrn: const SsbQrnConfig(sferic: SsbSfericConfig(rate: 3.5)),
      qrm: SsbQrmConfig(
        cw: SsbCwQrmConfig(db: -5, freqHz: cw, wpm: wpm),
        heterodyne: SsbHeterodyneConfig(db: -9, freqHz: het),
        voice: SsbVoiceQrmConfig(db: -5, offsetHz: voice),
      ),
      output: SsbOutputConfig(
        adjacent: _adjacent(adj, leak, db: 28, leakDb: 33),
        guard: const SsbOutputGuardConfig(splatterDb: -6),
      ),
    );
  }

  static SsbSimConfig _advancedConfig(int seed) {
    final (:het, :cw, :wpm, :voice, :adj, :leak) = _carrierPlacement(seed);
    return SsbSimConfig(
      receiver: SsbReceiverConfig(session: SsbSessionConfig(seed: seed)),
      qrn: const SsbQrnConfig(sferic: SsbSfericConfig(db: 2, rate: 5.5)),
      qrm: SsbQrmConfig(
        cw: SsbCwQrmConfig(db: -1.5, freqHz: cw, wpm: wpm),
        heterodyne: SsbHeterodyneConfig(db: -6, freqHz: het),
        rtty: const SsbRttyQrmConfig(db: -5.5),
        voice: SsbVoiceQrmConfig(db: -2, offsetHz: voice),
      ),
      output: SsbOutputConfig(
        adjacent: _adjacent(adj, leak, db: 34, leakDb: 35),
        guard: const SsbOutputGuardConfig(splatterDb: -3),
      ),
    );
  }

  static SsbAdjacentQrmConfig _adjacent(
    double offsetHz,
    double leakOffsetHz, {
    required double db,
    required double leakDb,
  }) => SsbAdjacentQrmConfig(
    db: db,
    offsetHz: offsetHz,
    leakDb: leakDb,
    leakOffsetHz: leakOffsetHz,
  );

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
  Uint8List bedPcm() =>
      _cachedBed ??= SsbBasebandSimulator(simConfig).renderLoopPcm(bedDuration);

  /// Calibrated playback gain for the receiver bed.
  ///
  /// - In Run and S&P modes, the white-noise floor inside [bedPcm] is already
  ///   calibrated to [noiseBedReferenceRms], so `profile.bedVolume` places the
  ///   band floor at the exact designed [TrainingDifficulty.targetSnrDb] below
  ///   incoming speech (and scales linearly with `profile.volume`).
  /// - In Pile-up mode, the gain is calibrated against the actual measured RMS
  ///   of [bedPcm] (including interferers) so the weakest competitor keeps its
  ///   configured [TrainingDifficulty.pileupCompetitorSnrDb] margin.
  double resolvedBedVolume() {
    if (profile.isPileup) {
      final measured = _cachedBedRms ??= pcmRms(bedPcm());
      if (measured <= 0) return 0;
      return (profile.pileupDesiredBedRms / measured) * profile.volume;
    }
    return profile.bedVolume *
        (noiseBedReferenceRms / simConfig.receiver.passband.noiseFloorRms);
  }

  /// Same calibration as [resolvedBedVolume], but using an RMS measured
  /// elsewhere (the worker or isolate that rendered the bed), so the UI thread
  /// never scans the 1.44 MB buffer again.
  double resolvedBedVolumeWith(double measuredRms) {
    if (profile.isPileup) {
      if (measuredRms <= 0) return 0;
      return (profile.pileupDesiredBedRms / measuredRms) * profile.volume;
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

  double _nextStationGain() {
    final (minDb, maxDb) = switch (profile.difficulty) {
      TrainingDifficulty.beginner => (0.0, 0.0),
      TrainingDifficulty.standard => (-1.5, 2.0),
      TrainingDifficulty.advanced => (-1.5, 2.5),
    };
    if (minDb == 0.0 && maxDb == 0.0) return 1;
    final db = minDb + _stationRandom.nextDouble() * (maxDb - minDb);
    return math.pow(10.0, db / 20.0).toDouble();
  }
}
