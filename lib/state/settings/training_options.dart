import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Mode, duration and difficulty of one training projection.
@immutable
class TrainingRunOptions {
  const new({
    required this.mode,
    required this.duration,
    required this.difficulty,
  });

  final TrainingMode mode;
  final int duration;
  final TrainingDifficulty difficulty;
}

/// Phonic type, accent and volume of one training projection.
@immutable
class TrainingAudioOptions {
  const new({
    required this.phonicType,
    required this.incomingAccent,
    required this.volume,
  });

  final PhonicType phonicType;
  final IncomingAccent incomingAccent;
  final double volume;
}

/// Training options shown by the topbar, the training/audio tabs and the
/// session card. Three-layer projection: live run > armed snapshot > ordinary
/// settings.
///
/// The fields are grouped into [TrainingRunOptions] and [TrainingAudioOptions]
/// so every constructor stays within the four-parameter ceiling
/// (docs/design/quality_gates_strict.md §3); the getters keep the flat read
/// API the UI already uses.
@immutable
class TrainingOptions {
  const new({required this.run, required this.audio});

  final TrainingRunOptions run;
  final TrainingAudioOptions audio;

  TrainingMode get mode => run.mode;

  int get duration => run.duration;

  TrainingDifficulty get difficulty => run.difficulty;

  PhonicType get phonicType => audio.phonicType;

  IncomingAccent get incomingAccent => audio.incomingAccent;

  double get volume => audio.volume;
}
