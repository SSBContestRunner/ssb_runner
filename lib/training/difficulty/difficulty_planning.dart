import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';

/// Which input decided the difficulty of the next round.
enum DifficultyPlanSource { challenge, replay, settings }

/// Effective difficulty of the next round, resolved once and shared by the
/// settings summary, the prewarmer, the run plan and the metadata display.
///
/// Precedence matches the run-plan resolver: an armed challenge wins; an armed
/// replay comes next; anything invalid or absent falls back to the ordinary
/// settings selection (never merged with the armed snapshot).
class PlannedDifficulty {
  const new({
    required this.resolved,
    required this.snapshot,
    required this.source,
  });

  final ResolvedDifficulty resolved;

  /// Frozen snapshot recorded with the next run.
  final DifficultySnapshot snapshot;
  final DifficultyPlanSource source;

  /// Stable identity: official preset id or `custom`.
  String get identityId => resolved.identity.presetId;

  String get fingerprint => snapshot.fingerprint;

  bool get isCustom => resolved.identity.isCustom;
}

/// Resolves the difficulty the next round will use.
PlannedDifficulty planNextDifficulty({
  required DifficultySelection selection,
  required String modeId,
  PendingChallenge? challenge,
  PendingReplay? replay,
}) {
  if (challenge != null) {
    final fromChallenge = _fromChallenge(challenge);
    if (fromChallenge != null) return fromChallenge;
    return _fromSettings(selection, modeId);
  }
  if (replay != null) {
    final fromReplay = _fromReplay(replay);
    if (fromReplay != null) return fromReplay;
  }
  return _fromSettings(selection, modeId);
}

PlannedDifficulty? _fromChallenge(PendingChallenge challenge) {
  final restored = restoreSessionDifficulty(
    difficultyId: challenge.difficultyId,
    modeId: challenge.modeId,
    snapshot: challenge.difficultySnapshot,
  );
  if (restored == null) return null;
  return PlannedDifficulty(
    resolved: restored,
    snapshot: DifficultySnapshot.capture(restored),
    source: DifficultyPlanSource.challenge,
  );
}

PlannedDifficulty? _fromReplay(PendingReplay replay) {
  if (replay.difficultyId == unknownReplayField) return null;
  final restored = restoreSessionDifficulty(
    difficultyId: replay.difficultyId,
    modeId: replay.modeId,
    snapshot: replay.difficultySnapshot,
  );
  if (restored == null) return null;
  return PlannedDifficulty(
    resolved: restored,
    snapshot: DifficultySnapshot.capture(restored),
    source: DifficultyPlanSource.replay,
  );
}

PlannedDifficulty _fromSettings(DifficultySelection selection, String modeId) {
  final resolved = resolveSelectionDifficulty(selection, modeId);
  return PlannedDifficulty(
    resolved: resolved,
    snapshot: DifficultySnapshot.capture(resolved),
    source: DifficultyPlanSource.settings,
  );
}
