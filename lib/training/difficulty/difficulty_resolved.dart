import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/resolved_environment.dart';
import 'package:ssb_runner/training/difficulty/resolved_noise.dart';
import 'package:ssb_runner/training/difficulty/resolved_pileup.dart';
import 'package:ssb_runner/training/difficulty/resolved_signal.dart';

/// Per-mode identity of a resolved difficulty.
class DifficultyIdentity {
  const new({
    required this.presetId,
    required this.sourcePresetId,
    required this.isCustom,
  });

  /// Official preset id, or `custom` for a custom configuration.
  final String presetId;

  /// Official preset the configuration is based on.
  final String sourcePresetId;
  final bool isCustom;
}

/// Fingerprints and version metadata of one resolution.
class DifficultyFingerprints {
  const new({
    required this.training,
    required this.bed,
    required this.presetVersion,
    required this.randomStreams,
  });

  /// SHA-256 over the effective training inputs and behavior versions.
  final String training;

  /// SHA-256 over only the inputs that shape the rendered bed PCM.
  final String bed;
  final int presetVersion;

  /// Effective random-stream layout: legacy shared streams for the official
  /// presets, per-source streams for custom configurations.
  final int randomStreams;
}

/// Effective audio parameters of one resolved difficulty.
class ResolvedAudio {
  const new({
    required this.incoming,
    required this.noise,
    required this.environment,
    required this.pileup,
  });

  final ResolvedVoice incoming;
  final ResolvedNoise noise;
  final ResolvedEnvironment environment;

  /// Null outside pile-up mode.
  final ResolvedPileup? pileup;
}

/// The single, immutable difficulty value a run uses.
///
/// Produced once at session start from a validated config and the mode, stored
/// in the run plan and carried through audio, review and replay.
class ResolvedDifficulty {
  const new({
    required this.identity,
    required this.fingerprints,
    required this.audio,
    required this.config,
  });

  final DifficultyIdentity identity;
  final DifficultyFingerprints fingerprints;
  final ResolvedAudio audio;
  final DifficultyConfig config;

  String get trainingFingerprint => fingerprints.training;
  String get bedFingerprint => fingerprints.bed;
  int get presetVersion => fingerprints.presetVersion;
  int get randomStreamVersion => fingerprints.randomStreams;

  bool get isPileup => audio.pileup != null;

  double get playbackRate => audio.incoming.playbackRate;
  double get processorDrive => audio.incoming.processorDrive;
  bool get stageHints => audio.incoming.stageHints;
  ResolvedStation get station => audio.incoming.station;
  ResolvedNoise get noise => audio.noise;
  ResolvedEnvironment get environment => audio.environment;
  ResolvedPileup? get pileup => audio.pileup;
}
