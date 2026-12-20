import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/new/run_plan_challenge_resolution.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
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
      return resolveChallengePlan(pendingChallenge) ??
          abortChallengePlan(pendingChallenge, settingsPlan);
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
    final abort = _replayAbort(
      pendingReplay,
      replayLog,
      definition,
      settingsPlan,
    );
    if (abort != null) return abort;
    return _pendingPlan(
      definition: definition!,
      session: RunPlanSession(
        modeId: pendingReplay.modeId,
        difficultyId: pendingReplay.difficultyId,
        difficultySnapshot: pendingReplay.difficultySnapshot,
      ),
      seeds: TrainingSeeds(
        questionSeed: pendingReplay.questionSeed,
        audioSeed: pendingReplay.audioSeed,
      ),
      runId: pendingReplay.runId,
    );
  }

  static RunPlan? _replayAbort(
    PendingReplay pendingReplay,
    ReplayLog? replayLog,
    ContestDefinition? definition,
    RunPlan settingsPlan,
  ) {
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
    return null;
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
    final sameDifficulty = _difficultyMatches(
      recordedId: session.difficultyId,
      recordedSnapshot: session.difficultySnapshot,
      pendingId: pendingReplay.difficultyId,
      pendingSnapshot: pendingReplay.difficultySnapshot,
    );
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

  /// Whether the recording and the pending snapshot describe the same
  /// difficulty. Two snapshots must agree on identity and fingerprint; a
  /// recording without a snapshot can only prove an official baseline.
  static bool _difficultyMatches({
    required String recordedId,
    required DifficultySnapshot? recordedSnapshot,
    required String pendingId,
    required DifficultySnapshot? pendingSnapshot,
  }) {
    if (recordedId != pendingId) return false;
    if (pendingSnapshot != null && recordedSnapshot != null) {
      return pendingSnapshot.fingerprint == recordedSnapshot.fingerprint &&
          pendingSnapshot.config == recordedSnapshot.config;
    }
    if (pendingSnapshot != null) {
      final preset = DifficultyPresetRegistry.presetForId(pendingId);
      return preset != null && pendingSnapshot.config == preset.config;
    }
    return true;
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
          difficultySnapshot: header.session.difficultySnapshot,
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
