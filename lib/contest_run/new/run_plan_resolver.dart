import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

/// Recorded events loaded for a replay, plus its optional run-start header.
class ReplayLog {
  const new({required this.answers, this.header});

  final List<TrainingRunEvent> answers;
  final RecordedRunHeader? header;

  bool get hasAnswers => answers.isNotEmpty;
}

/// Resolves what the next run actually uses (design §7.5).
///
/// A replay is only accepted when the pending snapshot and the recording
/// header agree on contest, mode and difficulty. The header is used for
/// verification only; a mismatch or a missing recording aborts the replay and
/// falls back to the ordinary settings instead of silently merging the two.
class RunPlanResolver {
  /// Resolves the plan for the next start.
  ///
  /// [settingsPlan] is the plan built from the ordinary settings; it is also
  /// the fallback of an abandoned replay or challenge, so a run never ends up
  /// with a half-applied snapshot.
  static RunPlan resolve({
    required RunPlan settingsPlan,
    PendingReplay? pendingReplay,
    ReplayLog? replayLog,
    PendingChallenge? pendingChallenge,
  }) {
    if (!_isRegistered(settingsPlan.contestId)) {
      log.warn(
        'unknown contest id in settings, falling back to the registry default',
        tag: 'contest.replay',
        fields: {'settingsContestId': settingsPlan.contestId},
      );
    }

    // A challenge is a complete plan of its own: the caller validates that it
    // is well formed, and an unusable one aborts back to the settings instead
    // of being merged with them.
    if (pendingChallenge != null) {
      return _resolveChallenge(pendingChallenge, settingsPlan) ??
          _abortChallenge(pendingChallenge, settingsPlan);
    }

    if (pendingReplay == null) {
      return settingsPlan;
    }

    return _resolveReplay(pendingReplay, replayLog, settingsPlan);
  }

  static bool _isRegistered(String contestId) =>
      ContestRegistry.canonicalId(contestId) != null;

  static ContestDefinition? _definitionOf(String contestId) =>
      ContestRegistry.byIdOrNull(ContestRegistry.canonicalId(contestId));

  static RunPlan _resolveReplay(
    PendingReplay pendingReplay,
    ReplayLog? replayLog,
    RunPlan settingsPlan,
  ) {
    final definition = _definitionOf(pendingReplay.contestId);
    if (_snapshotIncomplete(pendingReplay)) {
      return _resolveIncompleteSnapshot(pendingReplay, replayLog, settingsPlan);
    }

    if (definition == null) {
      log.warn(
        'pending replay contest id is not registered',
        tag: 'contest.replay',
        fields: {
          'replayRunId': pendingReplay.runId,
          'pendingContestId': pendingReplay.contestId,
        },
      );
      return _abort(
        settingsPlan,
        pendingReplay,
        ReplayAbortReason.contestUnknown,
        warnings: const ['replay_unknown_contest'],
      );
    }

    if (replayLog == null || !replayLog.hasAnswers) {
      return _abort(
        settingsPlan,
        pendingReplay,
        ReplayAbortReason.eventsMissing,
        warnings: const ['replay_events_missing'],
      );
    }

    if (!_headerMatches(replayLog.header, pendingReplay, definition)) {
      return _abort(
        settingsPlan,
        pendingReplay,
        ReplayAbortReason.headerMismatch,
        warnings: const ['replay_header_mismatch'],
      );
    }

    return _pendingPlan(
      definition: definition,
      session: RunPlanSession(
        modeId: pendingReplay.modeId,
        difficultyId: pendingReplay.difficultyId,
      ),
      seeds: TrainingSeeds(
        questionSeed: pendingReplay.questionSeed,
        audioSeed: pendingReplay.audioSeed,
      ),
      runId: pendingReplay.runId,
    );
  }

  static bool _snapshotIncomplete(PendingReplay pendingReplay) =>
      !pendingReplay.hasKnownContest ||
      !pendingReplay.hasKnownMode ||
      !pendingReplay.hasKnownDifficulty;

  /// Whether the recording header agrees with the pending snapshot. A recording
  /// without a header proves nothing and is accepted.
  static bool _headerMatches(
    RecordedRunHeader? header,
    PendingReplay pendingReplay,
    ContestDefinition definition,
  ) {
    if (header == null) {
      return true;
    }
    final session = header.session;
    final sameContest =
        ContestRegistry.canonicalId(session.contestId) == definition.id;
    final sameMode = session.modeId == pendingReplay.modeId;
    final sameDifficulty = session.difficultyId == pendingReplay.difficultyId;
    if (sameContest && sameMode && sameDifficulty) {
      return true;
    }
    log.warn(
      'replay header does not match the pending snapshot',
      tag: 'contest.replay',
      fields: {
        'replayRunId': pendingReplay.runId,
        'pendingContestId': pendingReplay.contestId,
        'pendingModeId': pendingReplay.modeId,
        'pendingDifficultyId': pendingReplay.difficultyId,
        'recordedContestId': session.contestId,
        'recordedModeId': session.modeId,
        'recordedDifficultyId': session.difficultyId,
      },
    );
    return false;
  }

  /// Legacy pending snapshots can lose their history entry. In that case the
  /// recording's own header is the only evidence of ownership; a concrete but
  /// unregistered id still aborts instead of falling back.
  static RunPlan _resolveIncompleteSnapshot(
    PendingReplay pendingReplay,
    ReplayLog? replayLog,
    RunPlan settingsPlan,
  ) {
    final header = replayLog?.header;
    final definition = header == null
        ? null
        : _definitionOf(header.session.contestId);
    if (header != null &&
        definition != null &&
        _headerProvesOwnership(header, replayLog)) {
      log.info(
        'replay proven by the recording header',
        tag: 'contest.replay',
        fields: {
          'replayRunId': pendingReplay.runId,
          'recordedContestId': header.session.contestId,
          'recordedModeId': header.session.modeId,
          'recordedDifficultyId': header.session.difficultyId,
        },
      );
      return _pendingPlan(
        definition: definition,
        session: RunPlanSession(
          modeId: header.session.modeId,
          difficultyId: header.session.difficultyId,
        ),
        seeds: header.environment.seeds,
        runId: pendingReplay.runId,
      );
    }
    log.warn(
      'replay snapshot is unknown and cannot be proven',
      tag: 'contest.replay',
      fields: {
        'replayRunId': pendingReplay.runId,
        'pendingContestId': pendingReplay.contestId,
        'pendingModeId': pendingReplay.modeId,
        'pendingDifficultyId': pendingReplay.difficultyId,
      },
    );
    return _abort(
      settingsPlan,
      pendingReplay,
      ReplayAbortReason.contestUnknown,
      warnings: const ['replay_unknown_contest'],
    );
  }

  static bool _headerProvesOwnership(
    RecordedRunHeader header,
    ReplayLog? replayLog,
  ) {
    final known =
        header.session.modeId != unknownReplayField &&
        header.session.difficultyId != unknownReplayField;
    return known && (replayLog?.hasAnswers ?? false);
  }

  static RunPlan _pendingPlan({
    required ContestDefinition definition,
    required RunPlanSession session,
    required TrainingSeeds seeds,
    required String runId,
  }) => RunPlan(
    definition: definition,
    session: session,
    setup: TrainingSetup(seeds: seeds, durationMinutes: 0),
    origin: RunPlanOrigin(
      source: RunPlanSource.pending,
      replay: RunPlanReplay(runId: runId),
    ),
  );

  /// Builds the challenge plan, or null when the snapshot cannot drive a run.
  ///
  /// A challenge never requires a local recording: the two seeds reproduce the
  /// question and audio sequences directly.
  static RunPlan? _resolveChallenge(
    PendingChallenge challenge,
    RunPlan settingsPlan,
  ) {
    final definition = _definitionOf(challenge.contestId);
    if (definition != null && _challengeValuesAreKnown(challenge)) {
      return RunPlan(
        definition: definition,
        session: RunPlanSession(
          modeId: challenge.modeId,
          difficultyId: challenge.difficultyId,
        ),
        setup: TrainingSetup(
          seeds: TrainingSeeds(
            questionSeed: challenge.questionSeed,
            audioSeed: challenge.audioSeed,
          ),
          durationMinutes: challenge.durationMinutes,
          accentId: challenge.accentId,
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

  /// Whether every value of [challenge] is one this build can run.
  static bool _challengeValuesAreKnown(PendingChallenge challenge) {
    final duration = challenge.durationMinutes;
    final knownDuration =
        duration >= SharePayload.minDurationMinutes &&
        duration <= SharePayload.maxDurationMinutes;
    final knownSession =
        _isKnownMode(challenge.modeId) &&
        _isKnownDifficulty(challenge.difficultyId);
    return knownSession && _isKnownAccent(challenge.accentId) && knownDuration;
  }

  static bool _isKnownMode(String id) =>
      TrainingMode.values.any((mode) => mode.id == id);

  static bool _isKnownDifficulty(String id) =>
      TrainingDifficulty.values.any((difficulty) => difficulty.id == id);

  static bool _isKnownAccent(String id) =>
      IncomingAccent.values.any((accent) => accent.id == id);

  static RunPlan _abortChallenge(
    PendingChallenge challenge,
    RunPlan settingsPlan,
  ) => settingsPlan.aborted(
    reason: ReplayAbortReason.challengeInvalid,
    warnings: const ['challenge_invalid'],
    contestName: challenge.contestName.isNotEmpty
        ? challenge.contestName
        : challenge.contestId,
  );

  static RunPlan _abort(
    RunPlan settingsPlan,
    PendingReplay pendingReplay,
    ReplayAbortReason reason, {
    required List<String> warnings,
  }) => settingsPlan.aborted(
    reason: reason,
    warnings: warnings,
    contestName: pendingReplay.contestName,
  );
}
