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
  pileup('pileup', 'Pile-up', 'Choose the target from overlapping callers');

  const TrainingMode(this.id, this.label, this.description);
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
    playbackRate: 1.0,
    targetSnrDb: 20,
    snrNoiseDb: 30,
    qrnRate: 0.2,
    qrnPeakDb: 12,
    interference: <NoiseInterference>{},
    qsbDepth: 0.00,
    qsbRate: 0.0,
    pileupCallers: 0,
    pileupFreqSpanHz: 300,
    interfererGain: 0.4,
    pileupOffsetSamples: 7200,
  ),
  standard(
    'standard',
    'Standard',
    playbackRate: 1.08,
    targetSnrDb: 10,
    snrNoiseDb: 20,
    qrnRate: 1.0,
    qrnPeakDb: 18,
    interference: <NoiseInterference>{NoiseInterference.heterodyneWhistle},
    qsbDepth: 0.10,
    qsbRate: 0.5,
    pileupCallers: 1,
    pileupFreqSpanHz: 500,
    interfererGain: 0.5,
    pileupOffsetSamples: 4800,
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
    },
    qsbDepth: 0.22,
    qsbRate: 1.0,
    pileupCallers: 2,
    pileupFreqSpanHz: 700,
    interfererGain: 0.6,
    pileupOffsetSamples: 3600,
  );

  const TrainingDifficulty(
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
    required this.pileupFreqSpanHz,
    required this.interfererGain,
    required this.pileupOffsetSamples,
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

  /// Maximum absolute carrier offset for a pile-up interferer, in Hz.
  final int pileupFreqSpanHz;

  /// Gain of each interferer relative to the target caller.
  final double interfererGain;

  /// Sample offset between pile-up callers at the project's 24 kHz rate.
  final int pileupOffsetSamples;

  /// Bed gain that turns the generated hiss into the requested SNR.
  ///
  /// Derived with the level model of design §5.1:
  ///
  /// ```
  /// N_total = R_speech · 10^(−targetSnrDb/20)
  /// N_clip  = R_speech · 10^(−snrNoiseDb/20)
  /// N_bed   = √(N_total² − N_clip²)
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

  static TrainingDifficulty fromId(String? id) =>
      TrainingDifficulty.values.firstWhere(
        (difficulty) => difficulty.id == id,
        orElse: () => TrainingDifficulty.standard,
      );
}

/// Session-level training parameters. Two independent seeds keep the question
/// sequence reproducible without the audio environment (and vice versa).
class AudioTrainingProfile {
  const AudioTrainingProfile({
    required this.difficulty,
    required this.volume,
    required this.questionSeed,
    required this.audioSeed,
  });

  final TrainingDifficulty difficulty;
  final double volume;
  final int questionSeed;
  final int audioSeed;

  double get playbackRate => difficulty.playbackRate;
  double get noiseBedGain => difficulty.noiseBedGain;

  /// Bed gain after the operator volume is applied.
  ///
  /// The same volume also scales inbound speech, so changing it moves the whole
  /// receive path and never changes the SNR.
  double get bedVolume => noiseBedGain * volume;

  double get qrnRate => difficulty.qrnRate;
  double get qrnPeakDb => difficulty.qrnPeakDb;
  Set<NoiseInterference> get interference => difficulty.interference;
  double get snrNoiseDb => difficulty.snrNoiseDb;
  double get qsbDepth => difficulty.qsbDepth;
  double get qsbRate => difficulty.qsbRate;
  int get pileupFreqSpanHz => difficulty.pileupFreqSpanHz;
  double get interfererGain => difficulty.interfererGain;

  factory AudioTrainingProfile.fromDifficulty({
    required TrainingDifficulty difficulty,
    required double volume,
    required int questionSeed,
    required int audioSeed,
  }) => AudioTrainingProfile(
    difficulty: difficulty,
    volume: volume,
    questionSeed: questionSeed,
    audioSeed: audioSeed,
  );
}

/// Applies deterministic, deliberately modest effects to remote-station PCM.
///
/// Input/output is mono 16-bit little-endian PCM at the project's 24 kHz rate.
/// One instance is created per session so the QSB phase is continuous across
/// clips instead of restarting from the loudest point every transmission.
/// The in-signal SNR noise is shaped by the same 300–2700 Hz SSB passband as
/// the receiver noise bed, so both layers share one colour.
class AudioTrainingEffects {
  AudioTrainingEffects(this.profile)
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
  Uint8List apply(Uint8List pcm, {bool normalize = true}) {
    if (pcm.isEmpty) return pcm;

    final levelled = normalize ? normalizeSpeechPcm(pcm) : pcm;
    final rateAdjusted = _resampleLinear(levelled, profile.playbackRate);
    final bytes = Uint8List.fromList(rateAdjusted);
    final data = ByteData.sublistView(bytes);
    const sampleRate = 24000.0;
    final startPhase = _phase;
    final angularRate = 2 * pi * profile.qsbRate;

    for (var offset = 0; offset + 1 < bytes.length; offset += 2) {
      final sample = data.getInt16(offset, Endian.little) / 32768.0;
      final second = (offset / 2) / sampleRate;
      final fade =
          1 -
          profile.qsbDepth *
              (0.5 + 0.5 * sin(startPhase + second * angularRate));
      final noise = _noiseScale == 0
          ? 0.0
          : _noiseShaper!.process(_random.nextAudioUnit() * 2 - 1) *
                _noiseScale;
      final adjusted = (sample * fade + noise) * profile.volume;
      data.setInt16(
        offset,
        (adjusted * 32767).round().clamp(-32768, 32767),
        Endian.little,
      );
    }

    if (profile.qsbRate > 0) {
      final seconds = (bytes.length / 2) / sampleRate;
      _phase = (startPhase + seconds * angularRate) % (2 * pi);
    }
    return bytes;
  }

  /// Linear-interpolating resample; avoids the aliasing of nearest-neighbour
  /// dropping at the Advanced playback rate.
  static Uint8List _resampleLinear(Uint8List pcm, double rate) {
    if (rate <= 1.001 || rate <= 0) return Uint8List.fromList(pcm);
    final inputSamples = pcm.length ~/ 2;
    if (inputSamples == 0) return Uint8List(0);
    final outputSamples = max(1, (inputSamples / rate).floor());
    final input = ByteData.sublistView(pcm);
    final output = Uint8List(outputSamples * 2);
    final outputData = ByteData.sublistView(output);
    for (var index = 0; index < outputSamples; index++) {
      final position = index * rate;
      final left = min(position.floor(), inputSamples - 1);
      final right = min(inputSamples - 1, left + 1);
      final fraction = position - left;
      final a = input.getInt16(left * 2, Endian.little);
      final b = input.getInt16(right * 2, Endian.little);
      outputData.setInt16(
        index * 2,
        (a + (b - a) * fraction).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
    return output;
  }
}
