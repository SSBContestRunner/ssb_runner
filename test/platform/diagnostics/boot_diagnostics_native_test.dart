import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_beat.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/diagnostics/boot_diagnostics_native.dart';

const String _stallKey = 'SSB_RUNNER_TEST_BOOT_STALL_MS';
const Map<String, String> _noEnvironment = <String, String>{};

void main() {
  late AppLogger previousLogger;
  late String? previousTraceDirectory;
  late String previousPhase;
  late String? previousStage;

  setUp(() {
    previousLogger = log;
    previousTraceDirectory = boot.nativeTraceDirectory;
    previousPhase = boot.phase;
    previousStage = boot.stage.value;

    installLogger(AppLogger.memoryBacked());
    boot
      ..nativeTraceDirectory = null
      ..phase = 'preFrame';
  });

  tearDown(() {
    installLogger(previousLogger);
    boot
      ..nativeTraceDirectory = previousTraceDirectory
      ..phase = previousPhase;
    boot.stage.value = previousStage;
  });

  String loggedLines() => log.diagnosticLines.join('\n');

  test('leaves the startup timeline untouched without a trace argument', () {
    configureBootDiagnostics(const <String>[], environment: _noEnvironment);

    expect(boot.nativeTraceDirectory, isNull);
    expect(boot.phase, 'preFrame');
    expect(boot.stage.value, isNull);
    expect(loggedLines(), isNot(contains('boot beat unavailable')));
  });

  test('ignores arguments that are not the boot trace directory', () {
    configureBootDiagnostics(const <String>[
      '--enable-software-rendering',
      '--foo=bar',
    ], environment: _noEnvironment);

    expect(boot.nativeTraceDirectory, isNull);
  });

  test('stores the boot trace directory passed by the runner', () {
    configureBootDiagnostics(const <String>[
      '--verbose',
      '--boot-trace-dir=/tmp/xyz',
    ], environment: _noEnvironment);

    expect(boot.nativeTraceDirectory, '/tmp/xyz');
    // The heartbeat is only linked into the Windows runner; everywhere else the
    // wiring reports the missing symbol and startup continues.
    final lines = loggedLines();
    if (loadBootBeat(DynamicLibrary.process()) == null) {
      expect(lines, contains('msg="boot beat unavailable"'));
      expect(lines, contains('reason="symbol"'));
    } else {
      expect(lines, isNot(contains('boot beat unavailable')));
    }
  });

  test('wires the native heartbeat when the symbol is available', () {
    final beats = <(int, int)>[];
    final step = boot.stepIndex;
    // `ready` makes the heartbeat send once and stop, so no timer is left.
    boot.phase = 'ready';

    configureBootDiagnostics(
      const <String>['--boot-trace-dir=/tmp/xyz'],
      environment: _noEnvironment,
      beatLoader: () =>
          (phase, stepIndex) => beats.add((phase, stepIndex)),
    );

    expect(boot.nativeTraceDirectory, '/tmp/xyz');
    expect(beats, <(int, int)>[(beatPhaseReady, step)]);
    expect(loggedLines(), isNot(contains('boot beat unavailable')));
  });

  test('does not stall for a missing, non-numeric or non-positive request', () {
    for (final request in const <String?>[null, '', 'abc', '0', '-5']) {
      final environment = <String, String>{};
      if (request != null) {
        environment[_stallKey] = request;
      }

      final stopwatch = Stopwatch()..start();
      configureBootDiagnostics(const <String>[], environment: environment);
      stopwatch.stop();

      expect(
        stopwatch.elapsed,
        lessThan(const Duration(seconds: 1)),
        reason: 'request "$request" must not sleep',
      );
      expect(boot.nativeTraceDirectory, isNull);
    }
  });

  test('stalls the UI isolate for the requested milliseconds', () {
    final stopwatch = Stopwatch()..start();
    configureBootDiagnostics(
      const <String>[],
      environment: const <String, String>{_stallKey: '1'},
    );
    stopwatch.stop();

    expect(
      stopwatch.elapsed,
      greaterThanOrEqualTo(const Duration(milliseconds: 1)),
    );
  });
}
