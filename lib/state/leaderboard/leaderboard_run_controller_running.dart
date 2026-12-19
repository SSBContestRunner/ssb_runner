part of 'leaderboard_run_controller.dart';

const Set<RankedRunPhase> _abandonablePhases = <RankedRunPhase>{
  RankedRunPhase.running,
  RankedRunPhase.startRetry,
  RankedRunPhase.failed,
  RankedRunPhase.interrupted,
};

/// Running-run actions exposed to the UI.
extension LeaderboardRunInputActions on RankedRunController {
  /// Records the current typed answer and advances to the next question.
  Future<RankedAnswerResult> submitAnswer(String callsign, String exchange) =>
      _submitAnswer(this, callsign, exchange);

  /// Skips the current question once its minimum serve gap has elapsed.
  Future<RankedSkipResult> skipQuestion() => _skipQuestion(this);

  /// Periodic UI tick; finishes the run at the logical end `1800000 ms`.
  Future<void> handleTick() => _handleTick(this);

  /// Explicit user-confirmed abandon; consumes the ticket without a score.
  Future<bool> abandon() => _abandon(this);
}

Future<RankedAnswerResult> _submitAnswer(
  RankedRunController c,
  String callsign,
  String exchange,
) async {
  if (c.runState.phase != RankedRunPhase.running) {
    return RankedAnswerResult.notRunning;
  }
  final question = c.runState.question;
  if (question == null) {
    return RankedAnswerResult.notRunning;
  }
  final anchor = c._anchor!;
  final elapsed = anchor.atMsFor(_clock(c).nowMs());
  if (elapsed >= kDurationMs) {
    await _finishRun(c);
    return RankedAnswerResult.finished;
  }
  final item = question.item;
  if (elapsed < c._lastServedAtMs + item.minAnswerMs) {
    return RankedAnswerResult.tooEarly;
  }
  final event = RankedAnswer(
    ordinal: question.ordinal,
    atMs: elapsed,
    callsign: callsign,
    exchange: exchange,
  );
  await _journal(c).answer(runId: c._ticket!.runId, event: event);
  c._answers.add(event);
  final nextServeAt = _nextServeAt(c, item.minServeMs, elapsed);
  c._nextState = c._copy(
    progress: RankedRunProgress(
      servedCount: c._served.length,
      answerCount: c._answers.length,
    ),
  );
  await _advanceTo(c, question.ordinal + 1, nextServeAt, elapsed);
  return RankedAnswerResult.recorded;
}

int _nextServeAt(RankedRunController c, int minServeMs, int answerAt) {
  final spacing = c._lastServedAtMs + minServeMs;
  final afterAnswer = answerAt + 1;
  return afterAnswer > spacing ? afterAnswer : spacing;
}

Future<void> _advanceTo(
  RankedRunController c,
  int nextOrdinal,
  int nextServeAt,
  int currentElapsed,
) async {
  final pack = c._pack!;
  if (nextOrdinal >= pack.items.length || nextServeAt >= kDurationMs) {
    return;
  }
  final waitMs = nextServeAt - currentElapsed;
  _scheduleTask(c, Duration(milliseconds: waitMs), () async {
    final nowAt = c._anchor!.atMsFor(_clock(c).nowMs());
    final atMs = nowAt > nextServeAt ? nowAt : nextServeAt;
    if (atMs >= kDurationMs) {
      return;
    }
    await _serveOrdinal(c, nextOrdinal, atMs);
  });
}

Future<RankedSkipResult> _skipQuestion(RankedRunController c) async {
  final question = c.runState.phase == RankedRunPhase.running
      ? c.runState.question
      : null;
  if (question == null) {
    return RankedSkipResult.notRunning;
  }
  final elapsed = c._anchor!.atMsFor(_clock(c).nowMs());
  if (elapsed >= kDurationMs) {
    await _finishRun(c);
    return RankedSkipResult.finished;
  }
  if (elapsed < c._lastServedAtMs + question.item.minServeMs) {
    return RankedSkipResult.tooEarly;
  }
  final nextOrdinal = question.ordinal + 1;
  c._nextState = c._copy(
    progress: RankedRunProgress(
      servedCount: c._served.length,
      answerCount: c._answers.length,
    ),
  );
  if (nextOrdinal >= c._pack!.items.length) {
    return RankedSkipResult.exhausted;
  }
  await _serveOrdinal(c, nextOrdinal, elapsed);
  return RankedSkipResult.served;
}

Future<void> _handleTick(RankedRunController c) async {
  if (c.runState.phase != RankedRunPhase.running) {
    return;
  }
  final anchor = c._anchor;
  if (anchor == null) {
    return;
  }
  if (anchor.atMsFor(_clock(c).nowMs()) >= kDurationMs) {
    await _finishRun(c);
  }
}

Future<void> _serveOrdinal(RankedRunController c, int ordinal, int atMs) async {
  final pack = c._pack!;
  final ticket = c._ticket!;
  final event = RankedServed(ordinal: ordinal, atMs: atMs);
  await _journal(c).served(runId: ticket.runId, event: event);
  c._served.add(event);
  c._lastServedAtMs = atMs;
  final question = RankedRunQuestion(
    ordinal: ordinal,
    item: pack.items[ordinal],
  );
  c._nextState = c._copy(
    phase: RankedRunPhase.running,
    progress: RankedRunProgress(
      question: question,
      servedCount: c._served.length,
      answerCount: c._answers.length,
    ),
  );
  await _playQuestion(c, question.item);
}

Future<void> _playQuestion(RankedRunController c, PackItem item) async {
  try {
    await _audio(c)
        .playQuestion(callsign: item.callsign, exchange: item.exchange);
  } on Object catch (_) {
    // Playback errors must not corrupt the recorded timeline.
  }
}

Future<void> _safeStopAudio(RankedRunController c) async {
  try {
    await _audio(c).stop();
  } on Object catch (_) {
    // Stopping audio is best effort during finish and abandon.
  }
}

Future<void> _finishRun(RankedRunController c) async {
  if (c.runState.phase != RankedRunPhase.running || c._finishRecorded) {
    return;
  }
  c._finishRecorded = true;
  c._epoch++;
  c._scheduler?.cancelAll();
  await _safeStopAudio(c);
  final ticket = c._ticket!;
  final pack = c._pack!;
  _capturePreview(c, ticket, pack);
  c._payload = _payloadFor(c, ticket);
  await _journal(c).finish(runId: ticket.runId, finishedAtMs: kDurationMs);
  c._nextState = c._copy(
    phase: RankedRunPhase.submitting,
    progress: RankedRunProgress(
      servedCount: c._served.length,
      answerCount: c._answers.length,
    ),
    outcome: const RankedRunOutcome(),
  );
  await _pending(c).writePendingRunId(ticket.runId);
  await _submitAttempt(c);
}

void _capturePreview(
  RankedRunController c,
  RankedTicket ticket,
  RankedPack pack,
) {
  final draft = RankedDraftJournal(
    runId: ticket.runId,
    served: List<RankedServed>.unmodifiable(c._served),
    answers: List<RankedAnswer>.unmodifiable(c._answers),
    finishedAtMs: kDurationMs,
  );
  final preview = RankedVerifiedPreview.fromJournal(pack: pack, journal: draft);
  c
    .._previewScore = preview.verifiedScore
    .._previewQsoCount = preview.verifiedQsoCount
    .._hasPreview = true;
}

SubmissionPayload _payloadFor(RankedRunController c, RankedTicket ticket) {
  return SubmissionPayload(
    ticketId: ticket.ticketId,
    runId: ticket.runId,
    packHash: ticket.packHash,
    finishedAtMs: kDurationMs,
    served: <ServedEvent>[
      for (final event in c._served)
        ServedEvent(ordinal: event.ordinal, atMs: event.atMs),
    ],
    answers: <AnswerEvent>[
      for (final event in c._answers)
        AnswerEvent(
          ordinal: event.ordinal,
          atMs: event.atMs,
          callsign: event.callsign,
          exchange: event.exchange,
        ),
    ],
  );
}

Future<bool> _abandon(RankedRunController c) async {
  final phase = c.runState.phase;
  final ticket = c.runState.ticket;
  if (ticket == null || !_abandonablePhases.contains(phase)) {
    _noteFailure(c, _clientOpFailure(LeaderboardClientFailure.invalidState));
    return false;
  }
  c._epoch++;
  c._pollEpoch++;
  c._scheduler?.cancelAll();
  await _safeStopAudio(c);
  try {
    await _api(c).abandonTicket(ticket.ticketId, reason: 'user');
  } on LeaderboardApiFailure catch (failure) {
    _noteFailure(c, _apiOpFailure(failure));
    return false;
  }
  await _journal(c).clear(ticket.runId);
  await _pending(c).writePendingRunId(null);
  await _pending(c).writeIssueAttemptId(null);
  c
    .._clearSensitive()
    .._nextState = RankedRunState(
      phase: RankedRunPhase.abandoned,
      session: RankedRunSession(ticket: ticket),
      progress: const RankedRunProgress(),
      outcome: const RankedRunOutcome(),
    );
  return true;
}
