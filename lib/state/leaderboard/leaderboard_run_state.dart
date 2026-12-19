import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_precheck.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_time_anchor.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_operation_failure.dart';

/// Phases of the ranked lobby and run state machine.
enum RankedRunPhase {
  idle,
  preparing,
  prechecking,
  starting,
  startRetry,
  running,
  submitting,
  result,
  pending,
  unknown,
  interrupted,
  failed,
  abandoned,
  expired,
  rejected,
}

/// Result of `RankedRunController.submitAnswer`.
enum RankedAnswerResult { recorded, tooEarly, finished, notRunning }

/// Result of `RankedRunController.skipQuestion`.
enum RankedSkipResult { served, exhausted, tooEarly, finished, notRunning }

/// Ticket, verified pack, monotonic anchor and retry deadline of the run.
class RankedRunSession {
  const new({this.ticket, this.pack, this.anchor, this.deadlineMonoMs});

  final RankedTicket? ticket;
  final RankedPack? pack;
  final RankedTimeAnchor? anchor;

  /// Local monotonic deadline derived from the ticket `expiresAt`.
  final int? deadlineMonoMs;
}

/// Currently served question of a running run.
class RankedRunQuestion {
  const new({required this.ordinal, required this.item});

  final int ordinal;
  final PackItem item;
}

/// Input progress of the current run and the local-preview mismatch flag.
class RankedRunProgress {
  const new({
    this.question,
    this.servedCount = 0,
    this.answerCount = 0,
    this.previewMismatch = false,
  });

  final RankedRunQuestion? question;
  final int servedCount;
  final int answerCount;

  /// True when the server score differed from the local verified preview.
  final bool previewMismatch;
}

/// Failure and rejection details of the latest phase.
class RankedRunOutcome {
  const new({
    this.failure,
    this.precheckFailure,
    this.rejectReason,
    this.result,
  });

  final LeaderboardOperationFailure? failure;
  final RankedPrecheckFailure? precheckFailure;
  final String? rejectReason;
  final LeaderboardRunResult? result;
}

/// Immutable state of the ranked lobby and run state machine.
class RankedRunState {
  const new({
    required this.phase,
    required this.session,
    required this.progress,
    required this.outcome,
  });

  /// Initial idle state.
  const new idle()
    : phase = RankedRunPhase.idle,
      session = const RankedRunSession(),
      progress = const RankedRunProgress(),
      outcome = const RankedRunOutcome();

  final RankedRunPhase phase;
  final RankedRunSession session;
  final RankedRunProgress progress;
  final RankedRunOutcome outcome;

  RankedTicket? get ticket => session.ticket;
  RankedPack? get pack => session.pack;
  RankedTimeAnchor? get anchor => session.anchor;
  int? get deadlineMonoMs => session.deadlineMonoMs;
  RankedRunQuestion? get question => progress.question;
  int? get currentOrdinal => question?.ordinal;
  PackItem? get currentItem => question?.item;
  int get servedCount => progress.servedCount;
  int get answerCount => progress.answerCount;
  bool get previewMismatch => progress.previewMismatch;
  LeaderboardOperationFailure? get failure => outcome.failure;
  RankedPrecheckFailure? get precheckFailure => outcome.precheckFailure;
  String? get rejectReason => outcome.rejectReason;
  LeaderboardRunResult? get result => outcome.result;

  /// Run identifier from the ticket or the latest server result.
  String? get runId => ticket?.runId ?? result?.runId;

  /// Retry delay suggested by the server for pending or rate-limited states.
  int? get retryAfterSeconds =>
      result?.retryAfterSeconds ?? failure?.retryAfterSeconds;
}
