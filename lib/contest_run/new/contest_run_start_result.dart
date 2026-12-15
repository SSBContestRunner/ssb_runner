import 'package:ssb_runner/contest_run/new/contest_run_plan_ports.dart';

/// Outcome of one `startContest` call, consumed by the RUN button so a replay
/// that had to be abandoned is explained instead of silently replaced.
class RunStartResult {
  const new({
    required this.started,
    required this.outcome,
    this.notices = const [],
  });
  factory fromPlan({
    required bool started,
    required RunPlan plan,
    List<String> notices = const [],
  }) => RunStartResult(
    started: started,
    outcome: RunStartOutcome(
      source: plan.source,
      abortedReason: plan.abortedReason,
      replayContestName: plan.abortedContestName,
    ),
    notices: notices,
  );

  final bool started;

  /// Where the run came from and why an armed replay was abandoned.
  final RunStartOutcome outcome;
  final List<String> notices;

  RunPlanSource get source => outcome.source;
  ReplayAbortReason? get abortedReason => outcome.abortedReason;
  String? get replayContestName => outcome.replayContestName;
}

/// The origin of a started run: its plan source and the abandoned replay, if
/// any.
class RunStartOutcome {
  const new({required this.source, this.abortedReason, this.replayContestName});

  final RunPlanSource source;
  final ReplayAbortReason? abortedReason;
  final String? replayContestName;
}
