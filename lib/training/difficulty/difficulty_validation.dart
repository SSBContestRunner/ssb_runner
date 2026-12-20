import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_mapping.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';

/// The first field of a config that falls outside its allowed range.
enum DifficultyConfigIssue {
  sourcePreset,
  speed,
  snr,
  stations,
  letterGap,
  weakestSnr,
}

/// Returns the first problem of [config], or null when it is valid.
///
/// The resolver never trusts a decoded slot or snapshot: every config passes
/// this check before it can drive a run.
DifficultyConfigIssue? validateDifficultyConfig(DifficultyConfig config) {
  final incoming = config.incoming;
  final layout = config.pileup.layout;
  final checks = <({DifficultyConfigIssue issue, bool ok})>[
    (
      issue: DifficultyConfigIssue.sourcePreset,
      ok: DifficultyPresetRegistry.isOfficialId(config.sourcePresetId),
    ),
    (
      issue: DifficultyConfigIssue.speed,
      ok: _inRange(
        incoming.voice.speedPercent,
        DifficultyMapping.minSpeedPercent,
        DifficultyMapping.maxSpeedPercent,
      ),
    ),
    (
      issue: DifficultyConfigIssue.snr,
      ok: _inRange(
        incoming.noise.targetSnrDb,
        DifficultyMapping.minSnrDb,
        DifficultyMapping.maxSnrDb,
      ),
    ),
    (
      issue: DifficultyConfigIssue.stations,
      ok: _inRange(
        layout.stations,
        DifficultyMapping.minStations,
        DifficultyMapping.maxStations,
      ),
    ),
    (
      issue: DifficultyConfigIssue.letterGap,
      ok: DifficultyMapping.letterGapChoicesMs.contains(layout.letterGapMs),
    ),
    (
      issue: DifficultyConfigIssue.weakestSnr,
      ok: _inRange(
        layout.weakestSnrDb,
        DifficultyMapping.minWeakestSnrDb,
        DifficultyMapping.maxWeakestSnrDb,
      ),
    ),
  ];
  for (final check in checks) {
    if (!check.ok) return check.issue;
  }
  return null;
}

bool _inRange(int value, int min, int max) => value >= min && value <= max;

/// Whether [config] satisfies every range and provenance rule.
bool isValidDifficultyConfig(DifficultyConfig config) =>
    validateDifficultyConfig(config) == null;
