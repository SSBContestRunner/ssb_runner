import 'package:ssb_runner/training/difficulty/difficulty_codec.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';

/// The compact per-run difficulty record stored in history, recordings and
/// armed sessions.
///
/// It holds the complete effective configuration plus the training fingerprint
/// recomputed on restore. A missing field, an unknown version or a fingerprint
/// mismatch makes the snapshot unusable instead of silently drifting.
class DifficultySnapshot {
  const new({required this.fingerprint, required this.config});

  factory capture(ResolvedDifficulty resolved) => DifficultySnapshot(
    fingerprint: resolved.trainingFingerprint,
    config: resolved.config,
  );

  final String fingerprint;
  final DifficultyConfig config;

  Map<String, Object> toJson() => {
    'fp': fingerprint,
    'c': encodeDifficultyConfig(config),
  };

  /// Decodes a snapshot; returns null when any field is malformed.
  static DifficultySnapshot? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final fingerprint = raw['fp'];
    final config = decodeDifficultyConfig(raw['c']);
    if (fingerprint is! String || fingerprint.isEmpty || config == null) {
      return null;
    }
    return DifficultySnapshot(fingerprint: fingerprint, config: config);
  }
}
