part of 'leaderboard_run_controller.dart';

const Set<RankedRunPhase> _busyPhases = <RankedRunPhase>{
  RankedRunPhase.preparing,
  RankedRunPhase.prechecking,
  RankedRunPhase.starting,
  RankedRunPhase.startRetry,
  RankedRunPhase.running,
  RankedRunPhase.submitting,
};

/// Preparation actions for the ranked lobby.
extension LeaderboardRunPrepareActions on RankedRunController {
  /// Loads `/me`, resumes an unstarted ticket or issues a fresh one, then
  /// prechecks and starts the run. Never runs twice concurrently.
  Future<void> prepare() => _prepare(this);

  /// Resumes the idempotent `start` after an explicit transport failure.
  Future<void> retryStart() => _retryStart(this);
}

Future<void> _prepare(RankedRunController c) async {
  if (_busyPhases.contains(c.runState.phase)) {
    return;
  }
  final pendingRunId = await _pending(c).readPendingRunId();
  if (pendingRunId != null) {
    await _restorePendingRun(c, pendingRunId);
    return;
  }
  c
    .._resetRun()
    .._nextState = const RankedRunState(
      phase: RankedRunPhase.preparing,
      session: RankedRunSession(),
      progress: RankedRunProgress(),
      outcome: RankedRunOutcome(),
    );
  final account = c.providerRef.read(
    leaderboardAccountControllerProvider.notifier,
  );
  await account.refresh();
  final accountState = c.providerRef.read(leaderboardAccountControllerProvider);
  final guard = _accountGuard(accountState);
  if (guard != null) {
    _failRun(c, guard);
    return;
  }
  final me = accountState.me!;
  final current = me.currentTicket;
  if (current != null) {
    await _handleCurrentTicket(c, current);
    return;
  }
  if (me.quota.remaining <= 0) {
    _failRun(c, _clientOpFailure(LeaderboardClientFailure.quotaExhausted));
    return;
  }
  await _issueTicketAndContinue(c);
}

LeaderboardOperationFailure? _accountGuard(LeaderboardAccountState account) {
  final me = account.me;
  if (account.status != LeaderboardAccountStatus.signedIn || me == null) {
    return account.failure ??
        _clientOpFailure(LeaderboardClientFailure.notSignedIn);
  }
  if (account.pendingDeletion) {
    return _clientOpFailure(LeaderboardClientFailure.pendingDeletionRestricted);
  }
  if (me.consentVersion != kConsentVersion) {
    return _clientOpFailure(LeaderboardClientFailure.consentRequired);
  }
  return null;
}

Future<void> _handleCurrentTicket(
  RankedRunController c,
  RankedTicket ticket,
) async {
  await _journal(c).clear(ticket.runId);
  await _pending(c).writeIssueAttemptId(null);
  c._ticket = ticket;
  if (ticket.startedAt != null) {
    c._nextState = c._copy(
      phase: RankedRunPhase.interrupted,
      session: RankedRunSession(ticket: ticket),
      progress: const RankedRunProgress(),
      outcome: const RankedRunOutcome(),
    );
    return;
  }
  await _precheckAndStart(c, ticket);
}

Future<void> _restorePendingRun(
  RankedRunController c,
  String pendingRunId,
) async {
  c._resetRun();
  await _journal(c).clear(pendingRunId);
  await _pending(c).writeIssueAttemptId(null);
  final open = LeaderboardRunResult.fromJson(<String, Object?>{
    'runId': pendingRunId,
    'state': 'open',
  });
  c._nextState = RankedRunState(
    phase: RankedRunPhase.unknown,
    session: const RankedRunSession(),
    progress: const RankedRunProgress(),
    outcome: RankedRunOutcome(result: open),
  );
}

Future<void> _issueTicketAndContinue(RankedRunController c) async {
  final store = _pending(c);
  var attemptId = await store.readIssueAttemptId();
  if (attemptId == null) {
    attemptId = _random(c).hexBytes(16);
    await store.writeIssueAttemptId(attemptId);
  }
  final RankedTicket ticket;
  try {
    ticket = await _api(c).issueTicket(attemptId);
  } on LeaderboardApiFailure catch (failure) {
    if (!_isUnknownOutcome(failure)) {
      await store.writeIssueAttemptId(null);
    }
    _failRun(c, _apiOpFailure(failure));
    return;
  }
  await store.writeIssueAttemptId(null);
  c._ticket = ticket;
  await _precheckAndStart(c, ticket);
}

Future<void> _retryStart(RankedRunController c) async {
  if (c.runState.phase != RankedRunPhase.startRetry) {
    return;
  }
  final ticket = c._ticket!;
  c._startAttempts = 0;
  c._nextState = c._copy(
    phase: RankedRunPhase.starting,
    session: RankedRunSession(ticket: ticket, pack: c._pack),
    outcome: const RankedRunOutcome(),
  );
  await _attemptStart(c, ticket);
}

bool _isUnknownOutcome(LeaderboardApiFailure failure) =>
    failure.isTransport || failure.statusCode >= 500;

void _failRun(
  RankedRunController c,
  LeaderboardOperationFailure failure, {
  RankedRunPhase phase = RankedRunPhase.failed,
  RankedPrecheckFailure? precheckFailure,
}) {
  c._nextState = c._copy(
    phase: phase,
    outcome: RankedRunOutcome(
      failure: failure,
      precheckFailure: precheckFailure,
    ),
  );
}
