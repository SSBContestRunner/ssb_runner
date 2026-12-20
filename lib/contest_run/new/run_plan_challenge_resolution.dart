import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

ContestDefinition? _definitionOf(String contestId) =>
    ContestRegistry.byIdOrNull(ContestRegistry.canonicalId(contestId));

/// Builds the challenge plan, or null when the snapshot cannot drive a run.
///
/// A challenge never requires a local recording: the two seeds reproduce the
/// question and audio sequences directly.
RunPlan? resolveChallengePlan(PendingChallenge challenge) {
  final definition = _definitionOf(challenge.contestId);
  if (definition != null && _challengeValuesAreKnown(challenge)) {
    return RunPlan(
      definition: definition,
      session: RunPlanSession(
        modeId: challenge.modeId,
        difficultyId: challenge.difficultyId,
        difficultySnapshot: challenge.difficultySnapshot,
      ),
      setup: TrainingSetup(
        seeds: TrainingSeeds(
          questionSeed: challenge.questionSeed,
          audioSeed: challenge.audioSeed,
        ),
        durationMinutes: challenge.durationMinutes,
        accentId: challenge.accentId,
        generation: challenge.generation,
      ),
      origin: RunPlanOrigin(
        source: RunPlanSource.challenge,
        challengeTarget: challenge.target,
      ),
    );
  }
  log.warn(
    'pending challenge cannot drive a run',
    tag: 'contest.challenge',
    fields: {
      'contestId': challenge.contestId,
      'modeId': challenge.modeId,
      'difficultyId': challenge.difficultyId,
      'accentId': challenge.accentId,
      'durationMinutes': challenge.durationMinutes,
    },
  );
  return null;
}

/// Aborts an unusable challenge back to the ordinary settings plan.
RunPlan abortChallengePlan(PendingChallenge challenge, RunPlan settingsPlan) =>
    settingsPlan.aborted(
      reason: ReplayAbortReason.challengeInvalid,
      warnings: const ['challenge_invalid'],
      contestName: challenge.contestName.isNotEmpty
          ? challenge.contestName
          : challenge.contestId,
    );

/// Whether every value of [challenge] is one this build can run.
bool _challengeValuesAreKnown(PendingChallenge challenge) {
  final duration = challenge.durationMinutes;
  final knownDuration =
      duration >= SharePayload.minDurationMinutes &&
      duration <= SharePayload.maxDurationMinutes;
  final knownSession =
      _isKnownMode(challenge.modeId) && _isKnownDifficulty(challenge);
  final compatible = challenge.generation.isCurrent;
  return knownSession &&
      challenge.hasKnownAccent &&
      knownDuration &&
      compatible;
}

bool _isKnownMode(String id) =>
    TrainingMode.values.any((mode) => mode.id == id);

/// A challenge difficulty is known when the session restores from it: an
/// official id with or without its baseline snapshot, or a custom id with a
/// valid matching snapshot.
bool _isKnownDifficulty(PendingChallenge challenge) =>
    restoreSessionDifficulty(
      difficultyId: challenge.difficultyId,
      modeId: challenge.modeId,
      snapshot: challenge.difficultySnapshot,
    ) !=
    null;
