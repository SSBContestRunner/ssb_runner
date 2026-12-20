/// How the next run is resolved, from the armed snapshots to its live engine.
///
/// The start sequence turns a resolved run plan into a running session; this
/// facade keeps its import list readable instead of pinning one import per step.
library;

export 'package:ssb_runner/audio/accent_policy.dart'
    show AccentPolicy, IncomingAccent;
export 'package:ssb_runner/common/app_info.dart' show AppInfo;
export 'package:ssb_runner/common/normalize_callsign.dart'
    show normalizeCallsign;
export 'package:ssb_runner/contest_run/new/contest_plan_outcome.dart'
    show PlanOutcome, applyPlanOutcome;
export 'package:ssb_runner/contest_run/new/contest_run_launcher.dart'
    show createContestRunManager;
export 'package:ssb_runner/contest_run/new/contest_run_plan_preparation.dart';
export 'package:ssb_runner/contest_run/new/contest_run_spec.dart'
    show
        ContestEngineDeps,
        ContestRunAnswerCallbacks,
        ContestRunCallbacks,
        ContestRunSpec;
export 'package:ssb_runner/contest_run/new/run_plan.dart'
    show
        RecordedRunHeader,
        ReplayAbortReason,
        RunPlan,
        RunPlanSession,
        RunPlanSource;
export 'package:ssb_runner/contest_run/new/run_plan_resolver.dart'
    show ReplayLog, RunPlanResolver;
export 'package:ssb_runner/contest_type/contest_definition.dart'
    show ContestRegistry;
