import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/share/share_poster_formatters.dart';

/// Read-only view of a challenge, whether it is still armed or already driving
/// a live run.
///
/// [ChallengeDisplayInfo.fromActiveRun] deliberately drops the
/// [PendingChallenge] reference: an
/// active session can never offer "cancel challenge", only "end session".
class ChallengeDisplayInfo {
  const new({
    required this.contest,
    required this.training,
    required this.target,
    this.pending,
  });

  factory fromPending(PendingChallenge pending) => ChallengeDisplayInfo(
    contest: (id: pending.contestId, name: pending.contestName),
    training: (
      modeId: pending.modeId,
      difficultyId: pending.difficultyId,
      difficultySnapshot: pending.difficultySnapshot,
      accentId: pending.accentId,
      durationMinutes: pending.durationMinutes,
    ),
    target: pending.target,
    pending: pending,
  );

  factory fromActiveRun(TrainingRunMetadata run) {
    final target = run.challengeTarget;
    if (target == null) {
      throw ArgumentError.value(
        run.runId,
        'run',
        'An active challenge display requires a challenge target',
      );
    }
    return ChallengeDisplayInfo(
      contest: (id: run.contestId, name: run.contestName),
      training: (
        modeId: run.modeId,
        difficultyId: run.difficultyId,
        difficultySnapshot: run.difficultySnapshot,
        accentId: run.accentId,
        durationMinutes: run.configuredDurationMinutes ?? 0,
      ),
      target: target,
    );
  }

  /// Contest id and display name of the challenged session.
  final ({String id, String name}) contest;

  /// The training configuration the challenge locks.
  final ({
    String modeId,
    String difficultyId,
    DifficultySnapshot? difficultySnapshot,
    String accentId,
    int durationMinutes,
  })
  training;

  final ChallengeTarget target;

  /// The armed snapshot; null once the run it started is live.
  final PendingChallenge? pending;

  /// True while the challenge drives a live run instead of waiting to start.
  bool get isActive => pending == null;

  String get contestId => contest.id;

  String get contestName => contest.name;

  String get modeId => training.modeId;

  String get difficultyId => training.difficultyId;

  String get accentId => training.accentId;

  int get durationMinutes => training.durationMinutes;

  bool get hasKnownContest => ContestRegistry.canonicalId(contest.id) != null;

  bool get hasKnownMode =>
      const {'run', 'search-and-pounce', 'pileup'}.contains(modeId);

  DifficultySnapshot? get difficultySnapshot => training.difficultySnapshot;

  bool get hasKnownDifficulty =>
      restoreSessionDifficulty(
        difficultyId: difficultyId,
        modeId: modeId,
        snapshot: difficultySnapshot,
      ) !=
      null;

  bool get hasKnownAccent => IncomingAccent.isKnownId(accentId);
}

String challengeTargetName(AppLocalizations l10n, ChallengeDisplayInfo info) =>
    info.target.challengerCallsign ?? l10n.challengeAnonymous;

String challengeContestLabel(ChallengeDisplayInfo info) =>
    info.hasKnownContest ? info.contestName : info.contestId;

String challengeModeLabel(AppLocalizations l10n, ChallengeDisplayInfo info) =>
    info.hasKnownMode ? l10n.trainingModeLabelById(info.modeId) : info.modeId;

String challengeDifficultyLabel(
  AppLocalizations l10n,
  ChallengeDisplayInfo info,
) => info.hasKnownDifficulty
    ? l10n.difficultyNameById(
        info.difficultyId,
        snapshot: info.difficultySnapshot,
      )
    : info.difficultyId;

String challengeTargetCapsuleText(
  AppLocalizations l10n,
  ChallengeDisplayInfo info,
) {
  final name = challengeTargetName(l10n, info);
  return '$name · ${formatShareNumber(info.target.score)}';
}

/// Verified-score difference against the challenge target, using the same
/// copy as the post-session VS card.
String challengeDeltaLabel(AppLocalizations l10n, int delta) {
  if (delta > 0) return l10n.challengeVsWin(delta);
  if (delta < 0) return l10n.challengeVsBehind(-delta);
  return l10n.challengeVsTie;
}
