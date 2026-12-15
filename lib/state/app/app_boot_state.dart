import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/settings/app_settings.dart';

/// Dependencies the ready state hands to the main page.
@immutable
class AppBootDeps {
  const new({required this.settings, this.warning});

  final AppSettings settings;

  /// Non-fatal problem to surface once the main page is up.
  final String? warning;
}

/// Startup states of `appBootProvider`.
sealed class AppBootState {
  const new();
}

class AppBootLoading extends AppBootState {
  const new();
}

class AppBootReady extends AppBootState {
  const new(this.deps);

  final AppBootDeps deps;
}

class AppBootFailed extends AppBootState {
  const new(this.message, {this.retryable = false, this.storage = false});

  final String message;

  /// Whether the page offers a reload. Only web storage failures do.
  final bool retryable;

  /// Whether the failure is about history storage, so the page can explain it
  /// instead of showing a raw driver error.
  final bool storage;
}

/// Set once the platform asked the app to exit.
class MainAppExitSignal {
  bool requested = false;
}
