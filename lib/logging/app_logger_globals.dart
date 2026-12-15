part of 'app_logger.dart';

/// Tag used when no subsystem is given.
const String defaultTag = 'app';

AppLogger? _current;

/// Global logging entry point.
///
/// Safe to call at any time: before [installLogger] it lazily falls back to a
/// console-only logger so early startup failures are never lost.
AppLogger get log => _current ??= AppLogger.consoleOnly();

/// Installs the process-wide logger.
void installLogger(AppLogger appLogger) => _current = appLogger;

bool _suppressPrintCapture = false;

/// An error paired with the stack trace captured at the throw site.
///
/// Keeping the pair in one argument is what lets the public log methods stay
/// within the four-parameter limit without losing the stack trace.
class CaughtError {
  const new(this.error, this.stackTrace);

  final Object? error;
  final StackTrace? stackTrace;
}

/// Zone hook that routes `print` output into the log stream.
///
/// A Windows release build runs as a GUI process with no console, so anything a
/// plugin writes through `print` would otherwise be discarded.
ZoneSpecification appZoneSpecification() {
  return ZoneSpecification(
    print: (self, parent, zone, line) {
      if (_suppressPrintCapture) {
        // Output produced by the logging pipeline itself: send it straight to
        // the real stdout to avoid an infinite loop.
        parent.print(zone, line);
        return;
      }

      _suppressPrintCapture = true;
      try {
        log.debug(line, tag: 'stdout');
      } finally {
        _suppressPrintCapture = false;
      }
    },
  );
}
