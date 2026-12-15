/// Settings providers, re-exported as one library so the UI keeps a single
/// import.
///
/// The declarations live in focused libraries because the strict quality gates
/// cap imports, public declarations and constructor parameters per file
/// (docs/design/quality_gates_strict.md §5):
///
/// * `settings/settings_snapshot.dart` — the immutable projection the UI
///   watches, grouped into cohesive value objects.
/// * `settings/settings_state_providers.dart` — the single write entry for
///   persisted settings.
/// * `settings/settings_derived_providers.dart` — the read-only projections.
/// * `settings/training_options.dart` — the three-layer training projection.
library;

export 'package:ssb_runner/state/settings/settings_derived_providers.dart';
export 'package:ssb_runner/state/settings/settings_snapshot.dart';
export 'package:ssb_runner/state/settings/settings_state_providers.dart';
export 'package:ssb_runner/state/settings/training_options.dart';
