import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_types.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_session.dart';

part 'training_profile_audio.dart';
part 'training_profile_effects.dart';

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
///
/// The values are grouped per audio layer because the strict gates cap every
/// constructor at four parameters (docs/design/quality_gates_strict.md §3); the
/// getters below are the read API.
enum TrainingDifficulty {
  beginner('beginner', 'Beginner'),
  standard('standard', 'Standard'),
  advanced('advanced', 'Advanced');

  new(this.id, this.label);

  final String id;
  final String label;

  /// Baseline configuration of this official preset.
  DifficultyConfig get config => DifficultyPresetRegistry.configForId(id)!;

  /// Resolves this preset for [mode] (cached; the value is immutable).
  ResolvedDifficulty resolve(TrainingMode mode) =>
      cachedResolvedDifficulty(this, mode);

  ResolvedDifficulty get _run => resolve(TrainingMode.run);
  ResolvedDifficulty get _pileup => resolve(TrainingMode.pileup);

  double get playbackRate => _run.playbackRate;

  /// Intended signal-to-noise ratio inside the SSB passband, in dB.
  double get targetSnrDb => _run.noise.targetSnrDb;

  /// In-signal noise floor relative to the normalised speech RMS, in dB.
  double get snrNoiseDb => _run.noise.clip.relativeDb;

  /// Average QRN (static crash) rate baked into the noise bed, bursts/second.
  double get qrnRate => _run.environment.qrn?.rate ?? 0;

  /// QRN crash peak relative to the hiss RMS, in dB.
  double get qrnPeakDb => _run.environment.qrn?.db ?? 0;

  double get qsbDepth => _run.environment.qsb?.depth ?? 0;
  double get qsbRate => _run.environment.qsb?.rate ?? 0;

  /// Inclusive lower bound for the random gap between consecutive pile-up
  /// callers, in milliseconds after the overall playback speed is applied.
  int get pileupMinGapMs => _pileup.pileup!.timing.minGapMs;

  /// Inclusive upper bound for the random gap between consecutive pile-up
  /// callers, in milliseconds after the overall playback speed is applied.
  int get pileupMaxGapMs => _pileup.pileup!.timing.maxGapMs;

  /// Linear gain of each competitor relative to the target caller.
  List<double> get pileupInterfererGains =>
      _pileup.pileup!.mix.separation.gains;

  /// Fixed linear attenuation applied to every station before mixing.
  double get pileupHeadroom => _pileup.pileup!.mix.separation.headroom;

  /// Per-station speech-rate spread (fraction, e.g. 0.07 = +/-7%).
  double get pileupSpeedSpread => _pileup.pileup!.mix.spread.speedSpread;

  /// Per-station peaking-EQ tilt around 1.2 kHz, in dB.
  double get pileupTimbreDb => _pileup.pileup!.mix.spread.timbreDb;

  /// Deterministic silence inserted between letters, at 24 kHz.
  int get pileupLetterGapSamples => _pileup.pileup!.timing.letterGapSamples;

  /// Small carrier offset applied only to the first competitor, in Hz.
  int get pileupFrequencyOffsetHz =>
      _pileup.pileup!.mix.spread.frequencyOffsetHz;

  /// Minimum SNR of the weakest competitor above the actual generated bed.
  double get pileupCompetitorSnrDb => _pileup.pileup!.mix.competitorSnrDb;

  /// Reference bed gain that turns the generated hiss into the requested SNR
  /// when both basic noise sources are on.
  double get noiseBedGain => _run.noise.environment.gain;

  /// RMS the pile-up bed must reach so the weakest competitor keeps
  /// [pileupCompetitorSnrDb] dB above it.
  double get pileupDesiredBedRms =>
      _pileup.pileup!.mix.desiredBedRms(referenceSpeechRms);

  static TrainingDifficulty fromId(String? id) =>
      TrainingDifficulty.values.firstWhere(
        (difficulty) => difficulty.id == id,
        orElse: () => TrainingDifficulty.standard,
      );
}
