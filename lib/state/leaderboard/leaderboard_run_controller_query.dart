part of 'leaderboard_run_controller.dart';

const Set<RankedRunPhase> _queryablePhases = <RankedRunPhase>{
  RankedRunPhase.pending,
  RankedRunPhase.unknown,
  RankedRunPhase.interrupted,
  RankedRunPhase.failed,
  RankedRunPhase.result,
  RankedRunPhase.rejected,
  RankedRunPhase.expired,
  RankedRunPhase.abandoned,
};

const Set<RankedRunPhase> _manualRetryPhases = <RankedRunPhase>{
  RankedRunPhase.failed,
  RankedRunPhase.unknown,
};

/// Result-query actions exposed to the UI.
extension LeaderboardRunQueryActions on RankedRunController {
  /// Queries `GET /runs/{runId}/result` once and applies the server state.
  Future<void> queryResult() => _queryResult(this);

  /// Resends the exact same payload bytes after an explicit user action.
  Future<bool> retrySubmit() => _retrySubmit(this);
}

void _schedulePoll(RankedRunController c, int retryAfterSeconds) {
  c._pollEpoch++;
  final token = c._pollEpoch;
  final seconds = retryAfterSeconds < 0 ? 0 : retryAfterSeconds;
  _scheduleTask(c, Duration(seconds: seconds), () async {
    if (c._pollEpoch != token) {
      return;
    }
    await _queryResult(c);
  });
}

Future<void> _queryResult(RankedRunController c) async {
  if (!_queryablePhases.contains(c.runState.phase)) {
    return;
  }
  final runId = c.runState.runId;
  if (runId == null) {
    return;
  }
  final LeaderboardRunResult result;
  try {
    result = await _api(c).getResult(runId);
  } on LeaderboardApiFailure catch (failure) {
    _noteQueryFailure(c, failure);
    return;
  }
  await _applyQueryResult(c, result);
}

void _noteQueryFailure(RankedRunController c, LeaderboardApiFailure failure) {
  final current = c.runState;
  c._nextState = c._copy(
    outcome: RankedRunOutcome(
      failure: _apiOpFailure(failure),
      precheckFailure: current.precheckFailure,
      rejectReason: current.rejectReason,
      result: current.result,
    ),
  );
}

Future<void> _applyQueryResult(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  if (result.isSettled) {
    if (result.isRejected) {
      await _applyRejectedResult(c, result);
      return;
    }
    await _applySettledResult(c, result);
    return;
  }
  if (result.state == LeaderboardRunState.abandoned ||
      result.state == LeaderboardRunState.expired ||
      result.state == LeaderboardRunState.voided) {
    await _applyTerminalResult(c, result);
    return;
  }
  if (result.state == LeaderboardRunState.pending) {
    await _applyQueryPending(c, result);
    return;
  }
  _applyOpenResult(c, result);
}

Future<void> _applyQueryPending(
  RankedRunController c,
  LeaderboardRunResult result,
) async {
  await _clearRunStorage(c, clearPendingRun: false);
  c._nextState = c._copy(
    phase: RankedRunPhase.pending,
    outcome: RankedRunOutcome(result: result),
  );
  _schedulePoll(c, result.retryAfterSeconds ?? 30);
}

void _applyOpenResult(RankedRunController c, LeaderboardRunResult result) {
  final phase = c.runState.phase == RankedRunPhase.pending
      ? RankedRunPhase.unknown
      : c.runState.phase;
  c._nextState = c._copy(
    phase: phase,
    outcome: RankedRunOutcome(result: result),
  );
}

Future<bool> _retrySubmit(RankedRunController c) {
  if (c._payload == null) {
    return Future<bool>.syncValue(false);
  }
  if (!_manualRetryPhases.contains(c.runState.phase) || !_withinDeadline(c)) {
    return Future<bool>.syncValue(false);
  }
  c._submitAttempts = 0;
  c._nextState = c._copy(
    phase: RankedRunPhase.submitting,
    outcome: const RankedRunOutcome(),
  );
  return _submitAttempt(c);
}
