import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_beat.dart';
import 'package:ssb_runner/logging/boot_trace.dart';

const String _bootTraceDirPrefix = '--boot-trace-dir=';
const String _bootStallEnv = 'SSB_RUNNER_TEST_BOOT_STALL_MS';

/// Wires the native startup timeline and the UI-isolate heartbeat.
///
/// The Windows runner passes `--boot-trace-dir`; the heartbeat symbol only
/// exists on that platform, so every other native target continues unchanged.
///
/// [environment] and [beatLoader] are the test seams behind the CI stall hook
/// and the heartbeat; both default to the production behaviour
/// (docs/design/test_coverage_95_design.md §3).
void configureBootDiagnostics(
  List<String> args, {
  @visibleForTesting Map<String, String>? environment,
  @visibleForTesting BootBeatFn? Function()? beatLoader,
}) {
  final nativeTraceDirectory = _bootTraceDirectory(args);
  if (nativeTraceDirectory != null) {
    boot.nativeTraceDirectory = nativeTraceDirectory;
    _startBootBeat(beatLoader ?? _loadBootBeat);
  }

  _maybeStallForTest(environment ?? Platform.environment);
}

/// Directory the Windows runner writes its native timeline to, if provided.
String? _bootTraceDirectory(List<String> args) {
  for (final arg in args) {
    if (arg.startsWith(_bootTraceDirPrefix)) {
      return arg.substring(_bootTraceDirPrefix.length);
    }
  }
  return null;
}

/// Reports UI-isolate liveness to the native startup watchdog.
///
/// Fundamentally optional: when the symbol is missing (macOS/Linux) startup
/// continues unchanged.
void _startBootBeat(BootBeatFn? Function() loadBeat) {
  final beat = loadBeat();
  if (beat == null) {
    log.debug(
      'boot beat unavailable',
      tag: 'boot',
      fields: <String, Object?>{'reason': 'symbol'},
    );
    return;
  }

  BootBeat(
    beat: beat,
    phase: () => boot.phase,
    step: () => boot.stepIndex,
  ).start();
}

/// Resolves the heartbeat symbol from the current process.
BootBeatFn? _loadBootBeat() => loadBootBeat(DynamicLibrary.process());

/// CI only: stalls the UI isolate so the native watchdog's `dart_stalled`
/// detection can be exercised.
void _maybeStallForTest(Map<String, String> environment) {
  final millis = int.tryParse(environment[_bootStallEnv] ?? '');
  if (millis == null || millis <= 0) {
    return;
  }
  sleep(Duration(milliseconds: millis));
}
