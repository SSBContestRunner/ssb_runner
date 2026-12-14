/// Application-level providers, re-exported as one library so the UI keeps a
/// single import.
///
/// The declarations live in focused libraries because the strict quality gates
/// cap imports and public declarations per file
/// (docs/design/quality_gates_strict.md §5):
///
/// * `app/app_runtime_providers.dart` — database, audio, catalogue and window
///   services built from the bootstrap bundle.
/// * `app/app_boot_state.dart` — the startup state machine values.
/// * `app/app_boot_providers.dart` — the startup sequence itself.
library;

export 'package:ssb_runner/state/app/app_boot_providers.dart';
export 'package:ssb_runner/state/app/app_boot_state.dart';
export 'package:ssb_runner/state/app/app_runtime_providers.dart';
