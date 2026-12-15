/// Contest session providers, re-exported as one library so the UI keeps a
/// single import.
///
/// The declarations live in focused libraries because the strict quality gates
/// cap public declarations per file (docs/design/quality_gates_strict.md §5):
///
/// * `contest/contest_core_providers.dart` — the manager, timer, input handler
///   and lifecycle phase.
/// * `contest/session_providers.dart` — the projections the console and the
///   session panel watch.
library;

export 'package:ssb_runner/state/contest/contest_core_providers.dart';
export 'package:ssb_runner/state/contest/session_providers.dart';
