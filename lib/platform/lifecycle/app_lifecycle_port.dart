import 'package:flutter/services.dart' show KeyEvent;

/// Receives every hardware key event the app sees.
typedef RawKeyHandler = bool Function(KeyEvent event);

/// Lifecycle phases the domain reacts to.
///
/// Mirrors `AppLifecycleState` without pulling `package:flutter/widgets.dart`
/// into the domain layer.
enum AppLifecyclePhase { resumed, inactive, paused, hidden, detached }

/// Lifecycle and keyboard access for a run, injected so
/// `lib/contest_run/` never depends on `WidgetsBinding`.
abstract interface class AppLifecyclePort {
  /// Starts observing the app lifecycle and the hardware keyboard.
  void attach({
    required void Function(AppLifecyclePhase phase) onPhase,
    required RawKeyHandler onKey,
  });

  /// Stops observing; safe to call more than once.
  void detach();
}
