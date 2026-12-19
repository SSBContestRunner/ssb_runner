part of 'leaderboard_run_controller.dart';

Future<void> _applySettledAck(
  RankedRunController c,
  LeaderboardSettledAck ack,
) async {
  if (ack.runResult.isRejected) {
    await _applyRejectedResult(c, ack.runResult);
    return;
  }
  await _applySettledResult(c, ack.runResult);
}

Future<void> _applySettledResult(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  if (result.isRejected) {
    await _applyRejectedResult(c, result);
    return;
  }
  final servedCount = c._served.length;
  final answerCount = c._answers.length;
  final mismatch = _previewMismatch(c, result);
  await _saveReviewOnce(c, result);
  await _clearRunStorage(c, clearPendingRun: true);
  c._nextState = c._copy(
    phase: RankedRunPhase.result,
    progress: RankedRunProgress(
      servedCount: servedCount,
      answerCount: answerCount,
      previewMismatch: mismatch,
    ),
    outcome: RankedRunOutcome(result: result),
  );
}

bool _previewMismatch(RankedRunController c, LeaderboardRunResult result) {
  if (!c._hasPreview) {
    return false;
  }
  final score = result.verifiedScore;
  final qsoCount = result.verifiedQsoCount;
  if (score == null || qsoCount == null) {
    return false;
  }
  return score != c._previewScore || qsoCount != c._previewQsoCount;
}

Future<void> _saveReviewOnce(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  if (c._reviewSaved) {
    return;
  }
  final ticket = c._ticket;
  final pack = c._pack;
  if (ticket == null || pack == null) {
    return;
  }
  c._reviewSaved = true;
  final summary = _summaryFor(ticket, result);
  final review = _reviewFor(c, ticket, result).withRanked(summary);
  try {
    await _reviewSink(c)(review);
  } on Object catch (_) {
    // Local history persistence must not turn a server verdict into failure.
  }
}

RankedRunSummary _summaryFor(RankedTicket ticket, LeaderboardRunResult result) {
  return RankedRunSummary(
    verdict: RankedVerdict(
      initialStatus: result.initialStatus ?? result.status ?? 'verified',
      status: result.status ?? 'verified',
      reviewReason: result.reviewReason,
      rejectReason: result.rejectReason,
    ),
    score: RankedScore(
      verifiedScore: result.verifiedScore ?? 0,
      verifiedQsoCount: result.verifiedQsoCount ?? 0,
      normalizedScore: result.normalizedScore ?? 0,
    ),
    pack: RankedPackIdentity(
      packHash: ticket.packHash,
      packLength: ticket.packLength,
    ),
    versions: RankedVersions(
      contentVersion: ticket.contentVersion,
      generatorVersion: ticket.generatorVersion,
      rulesetVersion: ticket.rulesetVersion,
      seedPoolVersion: ticket.seedPoolVersion,
    ),
  );
}

TrainingRunReview _reviewFor(
  RankedRunController c,
  RankedTicket ticket,
  LeaderboardRunResult result,
) {
  final startMs = c._startedAtServerMs ?? ticket.issuedAt;
  final qsoCount = result.verifiedQsoCount ?? 0;
  return TrainingRunReview(
    metadata: TrainingRunMetadata(
      session: TrainingSession(
        contestId: ticket.contestId,
        contestName: ticket.contestId,
        modeId: ticket.modeId,
        difficultyId: ticket.difficultyId,
      ),
      environment: TrainingRunEnvironment(
        seeds: TrainingSeeds(
          questionSeed: ticket.questionSeed,
          audioSeed: ticket.audioSeed,
        ),
        accentId: ticket.accentId,
        configuredDurationMinutes: ticket.durationSeconds ~/ 60,
        generation: TrainingGeneration(
          generatorVersion: ticket.generatorVersion,
          profile: 'ranked',
        ),
      ),
      start: TrainingRunStart(
        runId: ticket.runId,
        startedAt: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
      ),
    ),
    tally: TrainingRunTally(
      score: TrainingRunScore(
        score: result.verifiedScore ?? 0,
        qsoCount: qsoCount,
        correctCount: qsoCount,
      ),
      errors: const TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
    ),
    timing: TrainingRunTiming(
      endedAt: DateTime.fromMillisecondsSinceEpoch(
        startMs + kDurationMs,
        isUtc: true,
      ),
      endReason: 'ranked',
    ),
  );
}

Future<void> _applySubmissionRejection(
  RankedRunController c,
  LeaderboardRejection rejection,
) async {
  final servedCount = c._served.length;
  final answerCount = c._answers.length;
  await _clearRunStorage(c, clearPendingRun: true);
  c._nextState = c._copy(
    phase: RankedRunPhase.rejected,
    progress: RankedRunProgress(
      servedCount: servedCount,
      answerCount: answerCount,
    ),
    outcome: RankedRunOutcome(
      failure: _clientOpFailure(
        LeaderboardClientFailure.submissionRejected,
        detail: rejection.code,
      ),
      rejectReason: rejection.rejectReason,
    ),
  );
}

Future<void> _applyRejectedResult(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  final servedCount = c._served.length;
  final answerCount = c._answers.length;
  await _clearRunStorage(c, clearPendingRun: true);
  c._nextState = c._copy(
    phase: RankedRunPhase.rejected,
    progress: RankedRunProgress(
      servedCount: servedCount,
      answerCount: answerCount,
    ),
    outcome: RankedRunOutcome(
      rejectReason: result.rejectReason,
      result: result,
    ),
  );
}

Future<void> _applyPendingResult(
  RankedRunController c,
  int retryAfterSeconds,
) async {
  final runId = c.runState.runId!;
  final servedCount = c._served.length;
  final answerCount = c._answers.length;
  final pending = LeaderboardRunResult.fromJson(<String, Object?>{
    'runId': runId,
    'state': 'pending',
    'retryAfter': retryAfterSeconds,
  });
  await _clearRunStorage(c, clearPendingRun: false);
  c._nextState = c._copy(
    phase: RankedRunPhase.pending,
    progress: RankedRunProgress(
      servedCount: servedCount,
      answerCount: answerCount,
    ),
    outcome: RankedRunOutcome(result: pending),
  );
  _schedulePoll(c, retryAfterSeconds);
}

Future<void> _applyTerminalResult(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  await _clearRunStorage(c, clearPendingRun: true);
  if (result.state == LeaderboardRunState.voided) {
    _failRun(
      c,
      _clientOpFailure(
        LeaderboardClientFailure.runVoided,
        detail: result.rejectReason,
      ),
    );
    return;
  }
  final phase = result.state == LeaderboardRunState.abandoned
      ? RankedRunPhase.abandoned
      : RankedRunPhase.expired;
  c._nextState = c._copy(
    phase: phase,
    progress: const RankedRunProgress(),
    outcome: RankedRunOutcome(result: result),
  );
}

Future<void> _clearRunStorage(
  RankedRunController c, {
  required bool clearPendingRun,
}) async {
  final runId = c.runState.runId!;
  c._clearSensitive();
  await _journal(c).clear(runId);
  if (clearPendingRun) {
    await _pending(c).writePendingRunId(null);
    await _pending(c).writeIssueAttemptId(null);
  }
}

bool _withinDeadline(RankedRunController c) {
  final deadline = c._deadlineMonoMs;
  if (deadline == null) {
    return false;
  }
  return _clock(c).nowMs() <= deadline;
}
