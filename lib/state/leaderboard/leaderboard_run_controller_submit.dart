part of 'leaderboard_run_controller.dart';

Future<bool> _submitAttempt(RankedRunController c) async {
  if (c._submitInFlight) {
    return false;
  }
  final runId = c.runState.runId!;
  final payload = c._payload!;
  c._submitInFlight = true;
  c._submitAttempts++;
  try {
    final result = await _api(c).submitResult(runId, payload);
    await _handleSubmitResult(c, result);
  } on LeaderboardApiFailure catch (failure) {
    await _handleSubmitFailure(c, failure);
  } finally {
    c._submitInFlight = false;
  }
  return true;
}

Future<void> _handleSubmitResult(
  RankedRunController c,
  LeaderboardSubmitResult result,
) async {
  switch (result.outcome) {
    case LeaderboardSubmitOutcome.settled:
      await _applySettledAck(c, result.settled!);
    case LeaderboardSubmitOutcome.pending:
      await _applyPendingResult(c, result.retryAfterSeconds ?? 30);
    case LeaderboardSubmitOutcome.rejected:
      await _applySubmissionRejection(c, result.rejected!);
  }
}

Future<void> _handleSubmitFailure(
  RankedRunController c,
  LeaderboardApiFailure failure,
) async {
  if (failure.isUnauthorized) {
    _failRun(c, _apiOpFailure(failure));
    return;
  }
  if (_isDroppedFailure(failure)) {
    await _handleDroppedPayload(c, failure);
    return;
  }
  if (failure.statusCode == 409) {
    await _handleConflict(c, failure);
    return;
  }
  if (failure.isRateLimited) {
    _failRun(c, _apiOpFailure(failure));
    return;
  }
  if (_isUnknownOutcome(failure)) {
    await _recoverUnknownSubmission(c, failure);
    return;
  }
  await _clearRunStorage(c, clearPendingRun: true);
  _failRun(c, _apiOpFailure(failure));
}

bool _isDroppedFailure(LeaderboardApiFailure failure) =>
    _isMalformedFailure(failure) ||
    failure.statusCode == 403 ||
    failure.statusCode == 404 ||
    _isExpiredFailure(failure);

Future<void> _handleDroppedPayload(
  RankedRunController c,
  LeaderboardApiFailure failure,
) async {
  final malformed = _isMalformedFailure(failure);
  await _clearRunStorage(c, clearPendingRun: !malformed);
  final phase = _isExpiredFailure(failure)
      ? RankedRunPhase.expired
      : RankedRunPhase.failed;
  _failRun(c, _apiOpFailure(failure), phase: phase);
}

bool _isMalformedFailure(LeaderboardApiFailure failure) =>
    failure.statusCode == 400 ||
    failure.statusCode == 413 ||
    failure.code == LeaderboardErrorCodes.malformedPayload ||
    failure.code == LeaderboardErrorCodes.payloadTooLarge;

bool _isExpiredFailure(LeaderboardApiFailure failure) =>
    failure.statusCode == 410 ||
    failure.code == LeaderboardErrorCodes.ticketExpired ||
    failure.code == LeaderboardErrorCodes.ticketVoided;

Future<void> _recoverUnknownSubmission(
  RankedRunController c,
  LeaderboardApiFailure failure,
) async {
  final runId = c.runState.runId!;
  final LeaderboardRunResult result;
  try {
    result = await _api(c).getResult(runId);
  } on LeaderboardApiFailure catch (queryFailure) {
    _failRun(c, _apiOpFailure(queryFailure), phase: RankedRunPhase.unknown);
    return;
  }
  if (result.isSettled) {
    await _applySettledResult(c, result);
    return;
  }
  if (result.state == LeaderboardRunState.open) {
    await _resubmitOrStop(c, failure, result);
    return;
  }
  await _applyNonSettledResult(c, result);
}

Future<void> _resubmitOrStop(
  RankedRunController c,
  LeaderboardApiFailure failure,
  LeaderboardRunResult open,
) async {
  final policy = _policy(c);
  if (!_withinDeadline(c) || c._submitAttempts >= policy.maxAttempts) {
    await _clearRunStorage(c, clearPendingRun: false);
    c._nextState = c._copy(
      phase: RankedRunPhase.unknown,
      outcome: RankedRunOutcome(failure: _apiOpFailure(failure), result: open),
    );
    return;
  }
  c._nextState = c._copy(
    phase: RankedRunPhase.submitting,
    outcome: RankedRunOutcome(result: open),
  );
  _scheduleTask(
    c,
    policy.delayForAttempt(c._submitAttempts),
    () => _submitAttempt(c),
  );
}

Future<void> _applyNonSettledResult(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  if (result.state == LeaderboardRunState.pending) {
    await _applyPendingResult(c, result.retryAfterSeconds ?? 30);
    return;
  }
  await _applyTerminalResult(c, result);
}

Future<void> _handleConflict(
  RankedRunController c,
  LeaderboardApiFailure failure,
) async {
  final runId = c.runState.runId;
  if (runId != null) {
    try {
      final result = await _api(c).getResult(runId);
      await _applyConflictResult(c, result, failure);
      return;
    } on LeaderboardApiFailure {
      // Fall through to stop without resending the conflicting payload.
    }
  }
  await _clearRunStorage(c, clearPendingRun: false);
  _failRun(c, _apiOpFailure(failure));
}

Future<void> _applyConflictResult(
  RankedRunController c,
  LeaderboardRunResult result,
  LeaderboardApiFailure failure,
) async {
  if (result.isSettled) {
    await _applySettledResult(c, result);
    return;
  }
  if (result.state == LeaderboardRunState.abandoned ||
      result.state == LeaderboardRunState.expired ||
      result.state == LeaderboardRunState.voided) {
    await _applyTerminalResult(c, result);
    return;
  }
  await _clearRunStorage(c, clearPendingRun: false);
  c._nextState = c._copy(
    phase: RankedRunPhase.failed,
    outcome: RankedRunOutcome(failure: _apiOpFailure(failure), result: result),
  );
}
