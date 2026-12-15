import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/new/run_plan_resolver.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';

/// What the start attempt had to work with: the resolved plan and the armed
/// snapshots it was derived from.
class PlanOutcome {
  const new({
    required this.plan,
    this.pendingReplay,
    this.pendingChallenge,
    this.replayLog,
  });

  final RunPlan plan;
  final PendingReplay? pendingReplay;
  final PendingChallenge? pendingChallenge;
  final ReplayLog? replayLog;
}

/// Consumes the armed snapshot according to how the plan was resolved.
///
/// An abandoned replay or challenge is cleared so it cannot drive a second run;
/// a verified replay commits its snapshot to the ordinary settings; a challenge
/// never overwrites them.
void applyPlanOutcome(AppSettings settings, PlanOutcome outcome) {
  final plan = outcome.plan;
  if (plan.abortedReason != null) {
    if (plan.abortedReason == ReplayAbortReason.challengeInvalid) {
      settings.clearPendingChallenge();
    } else {
      settings.clearPendingReplay();
    }
    log.info(
      'contest.replay.abort',
      tag: 'contest',
      fields: {
        'reason': plan.abortedReason!.name,
        'pendingContestId': outcome.pendingReplay?.contestId,
        'pendingModeId': outcome.pendingReplay?.modeId,
        'pendingDifficultyId': outcome.pendingReplay?.difficultyId,
        'challengeContestId': outcome.pendingChallenge?.contestId,
        'challengeModeId': outcome.pendingChallenge?.modeId,
        'challengeDifficultyId': outcome.pendingChallenge?.difficultyId,
        'recordedContestId': outcome.replayLog?.header?.session.contestId,
        'recordedModeId': outcome.replayLog?.header?.session.modeId,
        'recordedDifficultyId': outcome.replayLog?.header?.session.difficultyId,
        'fallbackContestId': plan.contestId,
      },
    );
    return;
  }
  if (plan.source == RunPlanSource.pending) {
    // Only a verified replay turns the pending snapshot into ordinary
    // settings. One bump covers all three values plus the cleared snapshot.
    settings.commitRunSpec(plan);
    return;
  }
  if (plan.source == RunPlanSource.challenge) {
    // A challenge never overwrites the ordinary settings; only the armed
    // snapshot is consumed so it cannot drive the run twice.
    settings.clearPendingChallenge();
  }
}
