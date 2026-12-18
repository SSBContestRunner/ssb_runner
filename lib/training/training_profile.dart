import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/training/session_random.dart';

/// A practice profile is intentionally independent from a contest definition.
/// This keeps one ruleset usable in a clean beginner exercise and in a noisy
/// pile-up without duplicating the scoring implementation.
enum TrainingMode {
  run('run', 'Run', 'Callers answer your CQ in sequence'),
  searchAndPounce(
    'search-and-pounce',
    'S&P',
    'Find and work one station at a time',
  ),
  pileup('pileup', 'Pile-up', 'Pull and work any caller from the pile-up');

  new(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;

  static TrainingMode fromId(String? id) => TrainingMode.values.firstWhere(
    (mode) => mode.id == id,
    orElse: () => TrainingMode.run,
  );
}

/// Difficulty separates the receiver noise bed (constant hiss between signals)
/// from the in-signal SNR noise and the QSB envelope (see design §5.2).
///
/// The bed level is no longer a hand-tuned gain. [targetSnrDb] is the design
/// intent, and [noiseBedGain] is derived from it so that the bed, the in-signal
/// noise, the user volume and the speech reference level all share one budget.
enum TrainingDifficulty {
  beginner(
    'beginner',
    'Beginner',
    playbackRate: 1,
    targetSnrDb: 20,
    snrNoiseDb: 30,
    qrnRate: 0.2,
    qrnPeakDb: 12,
    interference: <NoiseInterference>{},
    qsbDepth: 0,
    qsbRate: 0,
    pileupCallers: 0,
    pileupMinGapMs: 500,
    pileupMaxGapMs: 800,
    pileupInterfererGains: <double>[0.794328],
    pileupHeadroom: 1,
    pileupSpeedSpread: 0.04,
    pileupTimbreDb: 2,
    pileupLetterGapSamples: 480,
    pileupFrequencyOffsetHz: 0,
    pileupCompetitorSnrDb: 26,
    adjacentBabbleDb: null,
  ),
  standard(
    'standard',
    'Standard',
    playbackRate: 1.08,
    targetSnrDb: 10,
    snrNoiseDb: 20,
    qrnRate: 1,
    qrnPeakDb: 18,
    interference: <NoiseInterference>{
      NoiseInterference.heterodyneWhistle,
      NoiseInterference.adjacentChannelBabble,
    },
    qsbDepth: 0.10,
    qsbRate: 0.5,
    pileupCallers: 2,
    pileupMinGapMs: 350,
    pileupMaxGapMs: 600,
    pileupInterfererGains: <double>[0.841395, 0.707946],
    pileupHeadroom: 0.90,
    pileupSpeedSpread: 0.06,
    pileupTimbreDb: 3,
    pileupLetterGapSamples: 720,
    pileupFrequencyOffsetHz: 50,
    pileupCompetitorSnrDb: 10,
    adjacentBabbleDb: -12,
  ),
  advanced(
    'advanced',
    'Advanced',
    playbackRate: 1.18,
    targetSnrDb: 3,
    snrNoiseDb: 13,
    qrnRate: 2.5,
    qrnPeakDb: 24,
    interference: <NoiseInterference>{
      NoiseInterference.heterodyneWhistle,
      NoiseInterference.mainsHum,
      NoiseInterference.digitalHash,
      NoiseInterference.adjacentChannelBabble,
    },
    qsbDepth: 0.22,
    qsbRate: 1,
    pileupCallers: 3,
    pileupMinGapMs: 250,
    pileupMaxGapMs: 450,
    pileupInterfererGains: <double>[0.841395, 0.749894, 0.707946],
    pileupHeadroom: 0.80,
    pileupSpeedSpread: 0.07,
    pileupTimbreDb: 4,
    pileupLetterGapSamples: 960,
    pileupFrequencyOffsetHz: 50,
    pileupCompetitorSnrDb: 6,
    adjacentBabbleDb: -8,
  );

  new(
    this.id,
    this.label, {
    required this.playbackRate,
    required this.targetSnrDb,
    required this.snrNoiseDb,
    required this.qrnRate,
    required this.qrnPeakDb,
    required this.interference,
    required this.qsbDepth,
    required this.qsbRate,
    required this.pileupCallers,
    required this.pileupMinGapMs,
    required this.pileupMaxGapMs,
    required this.pileupInterfererGains,
    required this.pileupHeadroom,
    required this.pileupSpeedSpread,
    required this.pileupTimbreDb,
    required this.pileupLetterGapSamples,
    required this.pileupFrequencyOffsetHz,
    required this.pileupCompetitorSnrDb,
    required this.adjacentBabbleDb,
  });

  final String id;
  final String label;
  final double playbackRate;

  /// Intended signal-to-noise ratio inside the SSB passband, in dB.
  final double targetSnrDb;

  /// In-signal noise floor below the normalised speech RMS, in dB.
  ///
  /// This is a *relative* level, not an absolute PCM amplitude; it is deducted
  /// from the total noise budget instead of being added on top of the bed.
  final double snrNoiseDb;

  /// Average QRN (static crash) rate baked into the noise bed, in bursts per
  /// second. Real HF band noise is not a dead, steady hiss.
  final double qrnRate;

  /// QRN crash peak relative to the hiss RMS, in dB.
  final double qrnPeakDb;

  /// Extra narrow-band interference layers enabled for this difficulty.
  final Set<NoiseInterference> interference;

  final double qsbDepth;
  final double qsbRate;

  /// Interfering callers mixed behind the target in pile-up mode.
  final int pileupCallers;

  /// Inclusive lower bound for the random gap between consecutive pile-up
  /// callers, in milliseconds after the overall playback speed is applied.
  final int pileupMinGapMs;

  /// Inclusive upper bound for the random gap between consecutive pile-up
  /// callers, in milliseconds after the overall playback speed is applied.
  final int pileupMaxGapMs;

  /// Linear gain of each interferer relative to the target caller.
  ///
  /// The gains are applied after all per-station processing and headroom, so a
  /// frequency shift or resample can never silently turn a -2 dB competitor
  /// into an -8 dB one.
  final List<double> pileupInterfererGains;

  /// Fixed linear attenuation applied to every station before mixing.
  ///
  /// Near-simultaneous callers would otherwise reach the peak ceiling and make
  /// the limiter pump the whole mix below the noise bed. The bed is scaled by
  /// the same factor during calibration, so the relative SNR is preserved.
  final double pileupHeadroom;

  /// Per-station speech-rate spread (fraction, e.g. 0.07 = +/-7%).
  final double pileupSpeedSpread;

  /// Per-station peaking-EQ tilt around 1.2 kHz, in dB.
  ///
  /// This is the fallback voice-separation cue when the operator pins a single
  /// accent, so every caller still has a distinct timbre.
  final double pileupTimbreDb;

  /// Deterministic silence inserted between letters, at 24 kHz.
  ///
  /// Different operators do not read a callsign at the same rhythm; the gap is
  /// a strong streaming cue and costs no extra assets.
  final int pileupLetterGapSamples;

  /// Small carrier offset applied only to the first interferer, in Hz.
  ///
  /// Large offsets are deliberately avoided: shifting an SSB voice by several
  /// hundred hertz destroys intelligibility and makes down-shifted stations
  /// several dB quieter after the passband filter.
  final int pileupFrequencyOffsetHz;

  /// Minimum SNR of the weakest competitor above the actual generated bed.
  final double pileupCompetitorSnrDb;

  /// Adjacent-channel babble level relative to the hiss, in dB.
  ///
  /// `null` disables the layer. It belongs to the generic interference floor,
  /// never to the question layer and never carries a copyable callsign.
  final double? adjacentBabbleDb;

  /// Bed gain that turns the generated hiss into the requested SNR.
  ///
  /// Derived with the level model of design §5.1:
  ///
  /// ```text
  /// N_total = R_speech * 10^(-SNR/20)
  /// N_clip  = R_speech * 10^(-snrNoiseDb/20)
  /// N_bed   = sqrt(N_total^2 - N_clip^2)
  /// bedGain = N_bed / R_bed
  /// ```
  double get noiseBedGain {
    final totalNoise = referenceSpeechRms * pow(10, -targetSnrDb / 20);
    final clipNoise = referenceSpeechRms * pow(10, -snrNoiseDb / 20);
    final bedNoise = sqrt(
      max(0.0, totalNoise * totalNoise - clipNoise * clipNoise),
    );
    return bedNoise / noiseBedReferenceRms;
  }

  /// RMS the pile-up bed must reach so the weakest competitor keeps
  /// [pileupCompetitorSnrDb] dB above it.
  ///
  /// The actual generated bed contains QRN, whistles, hum, hash and babble, so
  /// the player calibrates against its measured RMS instead of the hiss-only
  /// reference. This getter only defines the target.
  double get pileupDesiredBedRms {
    final weakestGain = pileupInterfererGains.reduce(min) * pileupHeadroom;
    return referenceSpeechRms *
        weakestGain *
        pow(10, -pileupCompetitorSnrDb / 20);
  }

  static TrainingDifficulty fromId(String? id) =>
      TrainingDifficulty.values.firstWhere(
        (difficulty) => difficulty.id == id,
        orElse: () => TrainingDifficulty.standard,
      );
}

/// Session-level training parameters. Two independent seeds keep the question
/// sequence reproducible without the audio environment (and vice versa).
class AudioTrainingProfile {
  const new({
    required this.difficulty,
    required this.volume,
    required this.questionSeed,
    required this.audioSeed,
    this.mode = TrainingMode.run,
  });
  factory fromDifficulty({
    required TrainingDifficulty difficulty,
    required double volume,
    required int questionSeed,
    required int audioSeed,
    TrainingMode mode = TrainingMode.run,
  }) => AudioTrainingProfile(
    difficulty: difficulty,
    volume: volume,
    questionSeed: questionSeed,
    audioSeed: audioSeed,
    mode: mode,
  );

  final TrainingDifficulty difficulty;
  final double volume;
  final int questionSeed;
  final int audioSeed;

  /// The training mode this environment is prepared for.
  ///
  /// It changes how the noise budget is spent: pile-up works several copyable
  /// stations, so the floor is calibrated against the weakest competitor
  /// instead of the target's SNR.
  final TrainingMode mode;

  double get playbackRate => difficulty.playbackRate;
  double get noiseBedGain => difficulty.noiseBedGain;

  bool get isPileup => mode == TrainingMode.pileup;

  /// Bed gain after the operator volume is applied.
  ///
  /// The same volume also scales inbound speech, so changing it moves the whole
  /// receive path and never changes the SNR.
  double get bedVolume => noiseBedGain * volume;

  /// Target RMS of the actual generated bed for pile-up.
  ///
  /// The player divides this by the measured bed RMS, so QRN and narrow-band
  /// interference cannot silently swallow the competitors.
  double get pileupDesiredBedRms => difficulty.pileupDesiredBedRms;

  double get qrnRate => difficulty.qrnRate;
  double get qrnPeakDb => difficulty.qrnPeakDb;
  Set<NoiseInterference> get interference => difficulty.interference;

  /// Pile-up is a voice-separation exercise, so the in-signal noise is 3 dB
  /// quieter than the same difficulty in Run mode. The talker bed is calibrated
  /// separately against the weakest competitor, so this relief only stops the
  /// clip noise from eating the remaining SNR budget.
  static const double pileupSnrNoiseReliefDb = 3;

  double get snrNoiseDb =>
      difficulty.snrNoiseDb + (isPileup ? pileupSnrNoiseReliefDb : 0);
  double get qsbDepth => difficulty.qsbDepth;
  double get qsbRate => difficulty.qsbRate;
  int get pileupMinGapMs => difficulty.pileupMinGapMs;
  int get pileupMaxGapMs => difficulty.pileupMaxGapMs;
  List<double> get pileupInterfererGains => difficulty.pileupInterfererGains;
  double get pileupHeadroom => difficulty.pileupHeadroom;
  double get pileupSpeedSpread => difficulty.pileupSpeedSpread;
  double get pileupTimbreDb => difficulty.pileupTimbreDb;
  int get pileupLetterGapSamples => difficulty.pileupLetterGapSamples;
  int get pileupFrequencyOffsetHz => difficulty.pileupFrequencyOffsetHz;
  double get pileupCompetitorSnrDb => difficulty.pileupCompetitorSnrDb;
  double? get adjacentBabbleDb => difficulty.adjacentBabbleDb;
}

/// Applies deterministic, deliberately modest effects to remote-station PCM.
///
/// Input/output is mono 16-bit little-endian PCM at the project's 24 kHz rate.
/// One instance is created per session so the QSB phase is continuous across
/// clips instead of restarting from the loudest point every transmission.
/// The in-signal SNR noise, the receiver noise bed, and incoming contest
/// speech all share the same 8th-order elliptic 300–2700 Hz SSB IF filter, so
/// every receive layer has one cohesive transceiver timbre.
class AudioTrainingEffects {
  new(this.profile)
    : _random = SessionRandom(profile.audioSeed),
      _noiseShaper = profile.snrNoiseDb <= 0 ? null : SsbNoiseShaper() {
    _noiseScale = _noiseShaper == null
        ? 0
        : referenceSpeechRms *
              pow(10, -profile.snrNoiseDb / 20) /
              _noiseShaper.inBandWhiteRms;
  }

  final AudioTrainingProfile profile;
  final SessionRandom _random;

  /// Session-level SSB passband for the in-signal noise. Null when no noise
  /// is requested; keeping the instance alive makes the noise continuous
  /// across clips instead of restarting with a filter transient each time.
  final SsbNoiseShaper? _noiseShaper;

  /// Scale that turns the shaper's unit-white output into the requested
  /// absolute RMS relative to the normalised speech level.
  late final double _noiseScale;

  /// Session-level QSB phase in radians, carried across clips.
  double _phase = 0;

  double get phase => _phase;

  /// Applies the receive chain to one inbound clip.
  ///
  /// Set [normalize] to false when the caller has already normalised the clip
  /// (pile-up normalises each station before mixing, then mixes linearly).
  /// Set [applyQsb] to false when the caller already applied a per-station QSB
  /// envelope before mixing, so the whole mix is not faded a second time.
  /// Set [applyVolume] to false when the caller applies user volume after a
  /// downstream level envelope (such as `SsbChannelSession`).
  Uint8List apply(
    Uint8List pcm, {
    bool normalize = true,
    bool applyQsb = true,
    bool applyVolume = true,
  }) {
    if (pcm.isEmpty) return pcm;

    final levelled = normalize ? normalizeSpeechPcm(pcm) : pcm;
    final rateAdjusted = resamplePcmLinear(levelled, profile.playbackRate);
    final bytes = Uint8List.fromList(rateAdjusted);
    final data = ByteData.sublistView(bytes);
    const sampleRate = 24000.0;
    final startPhase = _phase;
    final angularRate = 2 * pi * profile.qsbRate;
    final volume = applyVolume ? profile.volume : 1.0;

    for (var offset = 0; offset + 1 < bytes.length; offset += 2) {
      final sample = data.getInt16(offset, Endian.little) / 32768.0;
      final second = (offset / 2) / sampleRate;
      final fade = !applyQsb
          ? 1.0
          : 1 -
                profile.qsbDepth *
                    (0.5 + 0.5 * sin(startPhase + second * angularRate));
      final noise = _noiseScale == 0
          ? 0.0
          : _noiseShaper!.process(_random.nextAudioUnit() * 2 - 1) *
                _noiseScale;
      final adjusted = (sample * fade + noise) * volume;
      data.setInt16(
        offset,
        (adjusted * 32767).round().clamp(-32768, 32767),
        Endian.little,
      );
    }

    if (applyQsb && profile.qsbRate > 0) {
      final seconds = (bytes.length / 2) / sampleRate;
      _phase = (startPhase + seconds * angularRate) % (2 * pi);
    }
    return bytes;
  }
}

/// Applies only the QSB envelope to 16-bit mono PCM.
///
/// Pile-up needs one envelope per station. Applying the envelope to the mixed
/// buffer would make every caller fade together, which the ear hears as a
/// single source instead of several operators.
Uint8List applyQsbEnvelope(
  Uint8List pcm, {
  required double depth,
  required double rate,
  double phase = 0,
  double sampleRate = 24000,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0 || depth <= 0 || rate <= 0) {
    return Uint8List.fromList(pcm);
  }

  final input = ByteData.sublistView(pcm);
  final output = Uint8List(count * 2);
  final data = ByteData.sublistView(output);
  final angularRate = 2 * pi * rate / sampleRate;
  for (var index = 0; index < count; index++) {
    final envelope = 1 - depth * (0.5 + 0.5 * sin(phase + index * angularRate));
    final value = (input.getInt16(index * 2, Endian.little) * envelope)
        .round()
        .clamp(-32768, 32767);
    data.setInt16(index * 2, value, Endian.little);
  }
  return output;
}
