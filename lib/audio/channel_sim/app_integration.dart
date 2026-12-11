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
  SsbChannelSession(
    this.profile, {
    SsbSimConfig? simConfig,
    this.bedDuration = defaultBedDuration,
  }) : simConfig = simConfig ?? simConfigFor(profile),
       _stationRandom = math.Random(profile.audioSeed ^ 0x51A1),
       _noiseRandom = SessionRandom(profile.audioSeed),
       _ifFilter = SsbEllipticIfFilter(
         sampleRate: (simConfig ?? simConfigFor(profile)).sampleRate,
         lowHz: (simConfig ?? simConfigFor(profile)).lowHz,
         highHz: (simConfig ?? simConfigFor(profile)).highHz,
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
  double _qsbPhase = 0.0;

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
  static SsbSimConfig simConfigFor(AudioTrainingProfile profile) {
    final seed = profile.audioSeed;
    final rng = math.Random(seed ^ 0x7F4A);

    final hetFreqHz = 780.0 + rng.nextDouble() * 540.0;
    var cwFreqHz = 580.0 + rng.nextDouble() * 240.0;
    if ((cwFreqHz - hetFreqHz).abs() < 120.0) {
      cwFreqHz = hetFreqHz > 1000.0 ? hetFreqHz - 220.0 : hetFreqHz + 220.0;
    }
    final cwWpm = 19.0 + rng.nextDouble() * 6.0;
    final voiceSign = rng.nextBool() ? 1.0 : -1.0;
    final voiceOffsetHz = voiceSign * (135.0 + rng.nextDouble() * 85.0);
    final adjOffsetHz = 3800.0 + rng.nextDouble() * 550.0;
    final adjLeakOffsetHz = 360.0 + rng.nextDouble() * 140.0;

    return switch (profile.difficulty) {
      TrainingDifficulty.beginner => SsbSimConfig(
        seed: seed,
        noiseFloorRms: noiseBedReferenceRms,
        qrnDb: -6.0,
        qrnRate: 1.5,
      ),
      TrainingDifficulty.standard => SsbSimConfig(
        seed: seed,
        noiseFloorRms: noiseBedReferenceRms,
        qrnDb: 0.0,
        qrnRate: 3.5,
        hetDb: -9.0,
        hetFreqHz: hetFreqHz,
        cwDb: -5.0,
        cwFreqHz: cwFreqHz,
        cwWpm: cwWpm,
        cwIntermittent: true,
        voiceDb: -5.0,
        voiceOffsetHz: voiceOffsetHz,
        voiceTurnPauses: true,
        adjDb: 28.0,
        adjOffsetHz: adjOffsetHz,
        adjLeakDb: 33.0,
        adjLeakOffsetHz: adjLeakOffsetHz,
        splatterDb: -6.0,
      ),
      TrainingDifficulty.advanced => SsbSimConfig(
        seed: seed,
        noiseFloorRms: noiseBedReferenceRms,
        qrnDb: 2.0,
        qrnRate: 5.5,
        hetDb: -6.0,
        hetFreqHz: hetFreqHz,
        cwDb: -1.5,
        cwFreqHz: cwFreqHz,
        cwWpm: cwWpm,
        cwIntermittent: true,
        rttyDb: -5.5,
        rttyIntermittent: true,
        voiceDb: -2.0,
        voiceOffsetHz: voiceOffsetHz,
        voiceTurnPauses: true,
        adjDb: 34.0,
        adjOffsetHz: adjOffsetHz,
        adjLeakDb: 35.0,
        adjLeakOffsetHz: adjLeakOffsetHz,
        splatterDb: -3.0,
      ),
    };
  }

  /// Renders (and caches) one seamless loop of the receiver bed, 24 kHz PCM16.
  Uint8List bedPcm() =>
      _cachedBed ??= SsbBasebandSimulator(simConfig).renderLoopPcm(bedDuration);

  /// Calibrated playback gain for the receiver bed.
  ///
  /// - In Run and S&P modes, the white-noise floor inside [bedPcm] is already
  ///   calibrated to [noiseBedReferenceRms], so `profile.bedVolume` places the
  ///   band floor at the exact designed [TrainingDifficulty.targetSnrDb] below
  ///   incoming speech (and scales linearly with [profile.volume]).
  /// - In Pile-up mode, the gain is calibrated against the actual measured RMS
  ///   of [bedPcm] (including interferers) so the weakest competitor keeps its
  ///   configured [TrainingDifficulty.pileupCompetitorSnrDb] margin.
  double resolvedBedVolume() {
    if (profile.isPileup) {
      final measured = _cachedBedRms ??= pcmRms(bedPcm());
      if (measured <= 0) return 0.0;
      return (profile.pileupDesiredBedRms / measured) * profile.volume;
    }
    return profile.bedVolume * (noiseBedReferenceRms / simConfig.noiseFloorRms);
  }

  /// Same calibration as [resolvedBedVolume], but using an RMS measured
  /// elsewhere (the worker or isolate that rendered the bed), so the UI thread
  /// never scans the 1.44 MB buffer again.
  double resolvedBedVolumeWith(double measuredRms) {
    if (profile.isPileup) {
      if (measuredRms <= 0) return 0.0;
      return (profile.pileupDesiredBedRms / measuredRms) * profile.volume;
    }
    return profile.bedVolume * (noiseBedReferenceRms / simConfig.noiseFloorRms);
  }

  /// Full receive chain for one incoming contest transmission.
  ///
  /// Set [normalize] to false for pre-levelled pile-up mixes, and
  /// [applySignalPlan] to false when each station already carries its own
  /// frequency offset, strength, and QSB envelope (as in pile-up mode).
  Uint8List processIncoming(
    Uint8List pcm, {
    required double sessionSeconds,
    bool normalize = true,
    bool applySignalPlan = true,
  }) {
    if (pcm.isEmpty) return pcm;

    final sampleRate = simConfig.sampleRate;

    // 1. Level-normalise raw voice and apply difficulty playback speed.
    var current = normalize ? normalizeSpeechPcm(pcm) : pcm;
    current = resamplePcmLinear(current, profile.playbackRate);

    // 2. Subtle per-station carrier tuning offset (Run / S&P, Standard+).
    if (applySignalPlan && profile.difficulty != TrainingDifficulty.beginner) {
      final maxOffsetHz = profile.difficulty == TrainingDifficulty.advanced
          ? 35.0
          : 20.0;
      final offsetHz = (_stationRandom.nextDouble() * 2.0 - 1.0) * maxOffsetHz;
      if (offsetHz.abs() >= 3.0) {
        current = frequencyShiftPcm(
          current,
          shiftHz: offsetHz,
          sampleRate: sampleRate,
          bandLimit: false,
        );
      }
    }

    // 3. Convert to float, apply gentle HF TX speech processor, and pass
    //    through the exact same 8th-order Elliptic 300–2700 Hz SSB IF filter.
    final count = current.length ~/ 2;
    if (count == 0) return Uint8List(0);

    final inData = ByteData.sublistView(current);
    final samples = Float64List(count);
    for (var i = 0; i < count; i++) {
      samples[i] = inData.getInt16(i * 2, Endian.little) / 32768.0;
    }

    final procDrive = switch (profile.difficulty) {
      TrainingDifficulty.beginner => 1.15,
      TrainingDifficulty.standard => 1.55,
      TrainingDifficulty.advanced => 1.85,
    };
    if (applySignalPlan) {
      final invNorm = 1.0 / _tanh(procDrive * 0.35);
      for (var i = 0; i < count; i++) {
        // Gentle RF speech processor: lifts quiet syllables slightly and trims
        // vocal transients like an amateur transceiver mic compressor.
        samples[i] = 0.35 * _tanh(samples[i] * procDrive) * invNorm;
      }
    }

    _ifFilter.reset();
    _ifFilter.processInPlace(samples, count);

    // 4. Re-normalise post-IF active RMS so cutting <300 Hz and >2700 Hz never
    //    silently shifts the station's SNR relative to the noise bed.
    if (normalize) {
      final activeRms = _activeRms(samples, count);
      if (activeRms > 1e-6) {
        final scale = referenceSpeechRms / activeRms;
        for (var i = 0; i < count; i++) {
          samples[i] *= scale;
        }
      }
    }

    // 5. Realistic per-station strength spread + smooth continuous QSB +
    //    calibrated in-signal elliptic noise + user volume + soft edges.
    final stationGain = applySignalPlan ? _nextStationGain() : 1.0;
    final startPhase = _qsbPhase;
    final angularRate = 2.0 * math.pi * profile.qsbRate;
    final fadeSamples = math.min(
      math.max(1, sampleRate * 8 ~/ 1000),
      count ~/ 4,
    );
    final volume = profile.volume;

    final output = Uint8List(count * 2);
    final outData = ByteData.sublistView(output);
    for (var i = 0; i < count; i++) {
      final sec = i / sampleRate;
      final qsb =
          (!applySignalPlan || profile.qsbDepth <= 0 || profile.qsbRate <= 0)
          ? 1.0
          : 1.0 -
                profile.qsbDepth *
                    (0.5 + 0.5 * math.sin(startPhase + sec * angularRate));

      var edge = 1.0;
      if (i < fadeSamples) {
        edge = 0.5 - 0.5 * math.cos(math.pi * i / fadeSamples);
      } else if (i >= count - fadeSamples) {
        edge = 0.5 - 0.5 * math.cos(math.pi * (count - 1 - i) / fadeSamples);
      }

      final clipNoise = _inSignalNoiseScale == 0.0
          ? 0.0
          : _noiseShaper!.process(_noiseRandom.nextAudioUnit() * 2.0 - 1.0) *
                _inSignalNoiseScale;

      final combined =
          (samples[i] * stationGain * qsb * edge + clipNoise) * volume;
      final limited = _softLimit(combined, _outputPeakCeiling);
      outData.setInt16(
        i * 2,
        (limited * 32767.0).round().clamp(-32768, 32767),
        Endian.little,
      );
    }

    if (applySignalPlan && profile.qsbRate > 0) {
      _qsbPhase =
          (startPhase + (count / sampleRate) * angularRate) % (2.0 * math.pi);
    }

    return output;
  }

  double _nextStationGain() {
    final (minDb, maxDb) = switch (profile.difficulty) {
      TrainingDifficulty.beginner => (0.0, 0.0),
      TrainingDifficulty.standard => (-1.5, 2.0),
      TrainingDifficulty.advanced => (-1.5, 2.5),
    };
    if (minDb == 0.0 && maxDb == 0.0) return 1.0;
    final db = minDb + _stationRandom.nextDouble() * (maxDb - minDb);
    return math.pow(10.0, db / 20.0).toDouble();
  }
}

double _activeRms(Float64List samples, int count) {
  var peak = 0.0;
  for (var i = 0; i < count; i++) {
    final mag = samples[i].abs();
    if (mag > peak) peak = mag;
  }
  if (peak <= 1e-9) return 0.0;

  final threshold = math.max(peak * 0.02, 0.003);
  var start = 0;
  while (start < count && samples[start].abs() < threshold) {
    start++;
  }
  var end = count;
  while (end > start && samples[end - 1].abs() < threshold) {
    end--;
  }
  if (end <= start) return 0.0;

  var sumSq = 0.0;
  for (var i = start; i < end; i++) {
    final v = samples[i];
    sumSq += v * v;
  }
  return math.sqrt(sumSq / (end - start));
}

double _softLimit(double x, double ceiling) {
  final knee = ceiling * 0.80;
  final ax = x.abs();
  if (ax <= knee) return x;
  final headroom = ceiling - knee;
  final shaped = knee + headroom * _tanh((ax - knee) / headroom);
  return x < 0 ? -shaped : shaped;
}

double _tanh(double x) {
  if (x > 10.0) return 1.0;
  if (x < -10.0) return -1.0;
  final e2x = math.exp(2.0 * x);
  return (e2x - 1.0) / (e2x + 1.0);
}
