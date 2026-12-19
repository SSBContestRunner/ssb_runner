part of 'leaderboard_run_controller.dart';

Future<void> _precheckAndStart(
  RankedRunController c,
  RankedTicket ticket,
) async {
  c._nextState = c._copy(
    phase: RankedRunPhase.prechecking,
    session: RankedRunSession(ticket: ticket),
    progress: const RankedRunProgress(),
    outcome: const RankedRunOutcome(),
  );
  final poolLoader = c.providerRef.read(leaderboardPoolLoaderProvider);
  final latencyLoader = c.providerRef.read(leaderboardLatencyLoaderProvider);
  final List<PoolEntry> pool;
  try {
    pool = await poolLoader.load();
  } on Object catch (_) {
    await _abandonAfterPrecheck(c, ticket, detail: 'pool_unavailable');
    return;
  }
  final ContentLatencyManifest latency;
  try {
    latency = await latencyLoader.load();
  } on Object catch (_) {
    await _abandonAfterPrecheck(c, ticket, detail: 'latency_unavailable');
    return;
  }
  final result = _precheckTicket(pool, latency, ticket);
  if (!result.isSuccess) {
    await _abandonAfterPrecheck(
      c,
      ticket,
      precheckFailure: result.failure,
      detail: result.detail,
    );
    return;
  }
  final pack = result.pack;
  if (pack != null) {
    c._pack = pack;
  }
  await _attemptStart(c, ticket);
}

RankedPrecheckResult _precheckTicket(
  List<PoolEntry> pool,
  ContentLatencyManifest latency,
  RankedTicket ticket,
) => RankedPrecheck(pool: pool, latency: latency).check(ticket);

Future<void> _abandonAfterPrecheck(
  RankedRunController c,
  RankedTicket ticket, {
  RankedPrecheckFailure? precheckFailure,
  String? detail,
}) async {
  final reason = precheckFailure?.name ?? detail ?? 'unknown';
  try {
    await _api(c).abandonTicket(
      ticket.ticketId,
      reason: 'precheck_fail',
      precheckReason: reason,
    );
  } on LeaderboardApiFailure {
    // The precheck failure stays the primary outcome; no automatic retry.
  }
  c._nextState = c._copy(
    phase: RankedRunPhase.failed,
    session: RankedRunSession(ticket: ticket),
    progress: const RankedRunProgress(),
    outcome: RankedRunOutcome(
      failure: _clientOpFailure(
        LeaderboardClientFailure.precheckFailed,
        detail: detail ?? reason,
      ),
      precheckFailure: precheckFailure,
    ),
  );
}

Future<void> _attemptStart(RankedRunController c, RankedTicket ticket) async {
  c._startAttempts++;
  c._nextState = c._copy(
    phase: RankedRunPhase.starting,
    session: RankedRunSession(ticket: ticket, pack: c._pack),
    progress: const RankedRunProgress(),
    outcome: const RankedRunOutcome(),
  );
  final StartTicketResult result;
  try {
    result = await _api(c).startTicket(ticket.ticketId);
  } on LeaderboardApiFailure catch (failure) {
    _handleStartFailure(c, ticket, failure);
    return;
  }
  await _handleStartSuccess(c, ticket, result);
}

void _handleStartFailure(
  RankedRunController c,
  RankedTicket ticket,
  LeaderboardApiFailure failure,
) {
  if (_isUnknownOutcome(failure)) {
    final policy = _policy(c);
    if (c._startAttempts < policy.maxAttempts) {
      _scheduleTask(
        c,
        policy.delayForAttempt(c._startAttempts),
        () => _attemptStart(c, ticket),
      );
      return;
    }
    _failRun(c, _apiOpFailure(failure), phase: RankedRunPhase.startRetry);
    return;
  }
  final expired = _isExpiredStartFailure(failure);
  _failRun(
    c,
    _apiOpFailure(failure),
    phase: expired ? RankedRunPhase.expired : RankedRunPhase.failed,
  );
}

bool _isExpiredStartFailure(LeaderboardApiFailure failure) =>
    failure.statusCode == 410 ||
    failure.code == LeaderboardErrorCodes.ticketExpired ||
    failure.code == LeaderboardErrorCodes.ticketVoided;

Future<void> _handleStartSuccess(
  RankedRunController c,
  RankedTicket ticket,
  StartTicketResult result,
) async {
  final anchor = _anchorFromStart(result);
  if (anchor == null) {
    _failRun(c, _clientOpFailure(LeaderboardClientFailure.invalidTimeAnchor));
    return;
  }
  final now = _clock(c).nowMs();
  final problem = _anchorProblem(anchor, now);
  if (problem != null) {
    _failRun(c, problem);
    return;
  }
  c
    .._anchor = anchor
    .._startedAtServerMs = result.startedAt
    .._deadlineMonoMs = anchor.monoMsForServerMs(result.expiresAt)
    .._startAttempts = 0;
  c._nextState = c._copy(
    phase: RankedRunPhase.starting,
    session: RankedRunSession(
      ticket: ticket,
      pack: c._pack,
      anchor: anchor,
      deadlineMonoMs: c._deadlineMonoMs,
    ),
    progress: const RankedRunProgress(),
    outcome: const RankedRunOutcome(),
  );
  await _serveOrdinal(c, 0, anchor.atMsFor(now));
  _scheduleTask(
    c,
    Duration(milliseconds: kDurationMs - anchor.elapsedAt(now)),
    () => _finishRun(c),
  );
}

RankedTimeAnchor? _anchorFromStart(StartTicketResult result) {
  try {
    return RankedTimeAnchor(
      server: RankedServerStart(
        startedAt: result.startedAt,
        serverNow: result.serverNow,
      ),
      monotonic: RankedMonotonicSample(
        sendMonoMs: result.timing.sentMonoMs,
        recvMonoMs: result.timing.receivedMonoMs,
      ),
    );
  } on RankedTimeAnchorException {
    return null;
  }
}

LeaderboardOperationFailure? _anchorProblem(RankedTimeAnchor anchor, int now) {
  if (!anchor.withinTolerance) {
    return _clientOpFailure(LeaderboardClientFailure.timeAnchorBudgetExceeded);
  }
  if (!anchor.canServeFirstQuestion(now)) {
    return _clientOpFailure(LeaderboardClientFailure.firstQuestionWindowMissed);
  }
  return null;
}
