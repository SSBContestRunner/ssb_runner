import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/platform/exit/exit_port_native.dart';

const Map<String, String> _noEnvironment = <String, String>{};

/// Stands in for the process-ending calls and records what the exit path did.
class _ExitProbe {
  new({this.killSucceeds = true, this.stopMonitor, this.deinit, this.flush});

  final List<String> steps = <String>[];
  final List<int> kills = <int>[];
  final List<int> exitCodes = <int>[];
  final List<String> failedSteps = <String>[];

  AppExitResponse? response;
  bool completed = false;

  /// Whether the injected `killPid` reports success.
  final bool killSucceeds;

  /// Replacements for single exit steps; `null` keeps the recording default.
  final AsyncAction? stopMonitor;
  final AsyncAction? deinit;
  final AsyncAction? flush;

  /// Starts the request without awaiting it: the hard-exit paths never answer.
  void start({
    required AudioInitTracker audio,
    Map<String, String> environment = _noEnvironment,
    Duration fallbackTimeout = const Duration(seconds: 5),
    Duration settleTimeout = const Duration(seconds: 2),
  }) {
    unawaited(
      handlePlatformExitRequest(
        audio: audio,
        stopAudioMonitor: stopMonitor ?? _stopAudioMonitor,
        plan: ExitCleanupPlan(
          deinitAudio: deinit ?? _deinitAudio,
          flushLogs: flush ?? _flushLogs,
          onError: (step, error, stackTrace) => failedSteps.add(step),
        ),
        ports: ExitProcessPorts(
          killPid: _killPid,
          exitProcess: exitCodes.add,
          environment: environment,
          timeouts: ExitRequestTimeouts(
            fallback: fallbackTimeout,
            settle: settleTimeout,
          ),
        ),
      ).then(_record),
    );
  }

  Future<void> _stopAudioMonitor() async => steps.add('monitor');

  Future<void> _deinitAudio() async => steps.add('deinit');

  Future<void> _flushLogs() async => steps.add('flush');

  bool _killPid(int value) {
    kills.add(value);
    return killSucceeds;
  }

  void _record(AppExitResponse value) {
    response = value;
    completed = true;
  }
}

List<String> _traceLines(Directory directory) {
  final file = File('${directory.path}/exit_$pid.log');
  if (!file.existsSync()) {
    return const <String>[];
  }
  return file.readAsLinesSync();
}

final RegExp _markPattern = RegExp(r' mark=(\S+) ');

List<String> _marks(Directory directory) {
  return <String>[
    for (final line in _traceLines(directory))
      _markPattern.firstMatch(line)?.group(1) ?? 'unparsable',
  ];
}

void main() {
  late Directory traceDirectory;
  late AppLogger logger;

  setUp(() {
    traceDirectory = Directory.systemTemp.createTempSync('exit_port_test');
    boot.nativeTraceDirectory = traceDirectory.path;
    boot.lastStep = null;
    logger = AppLogger.memoryBacked();
    installLogger(logger);
  });

  tearDown(() {
    boot.nativeTraceDirectory = null;
    boot.lastStep = null;
    installLogger(AppLogger.consoleOnly());
    if (traceDirectory.existsSync()) {
      traceDirectory.deleteSync(recursive: true);
    }
  });

  test('answers exit once the cleanup settled and disposed', () {
    fakeAsync((async) {
      final probe = _ExitProbe()..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 3));

      expect(probe.response, AppExitResponse.exit);
      expect(probe.completed, isTrue);
      expect(probe.steps, <String>['monitor', 'deinit', 'flush']);
      expect(probe.kills, isEmpty);
      expect(probe.exitCodes, isEmpty);
      expect(probe.failedSteps, isEmpty);
      expect(_marks(traceDirectory), <String>[
        'enter',
        'logged',
        'audio_monitor_stopped',
        'settled',
        'deinit_done',
        'answering_exit',
      ]);
    });
  });

  test('an answered request disarms the watchdog', () {
    fakeAsync((async) {
      final probe = _ExitProbe()..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 1));
      expect(probe.response, AppExitResponse.exit);

      // The watchdog only guards an unanswered request. A fallback that stays
      // armed after the answer terminates whatever runs next in the process,
      // which is how it killed the `flutter test` process of the suite covering
      // this file once a loaded runner pushed the remaining tests past the
      // five-second bound.
      async.elapse(const Duration(seconds: 10));

      expect(probe.kills, isEmpty);
      expect(probe.exitCodes, isEmpty);
      expect(_marks(traceDirectory), isNot(contains('fallback_fired')));
    });
  });

  test('cancels the watchdog timer once cleanup answers exit', () {
    fakeAsync((async) {
      final probe = _ExitProbe()..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 10));

      expect(probe.response, AppExitResponse.exit);
      expect(probe.completed, isTrue);
      expect(probe.kills, isEmpty);
      expect(probe.exitCodes, isEmpty);
      expect(_marks(traceDirectory), isNot(contains('fallback_fired')));
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('exit fallback fired'),
        ),
        isFalse,
      );
    });
  });

  test('honours the injected settle timeout', () {
    fakeAsync((async) {
      final audio = AudioInitTracker();
      unawaited(audio.start(() => Completer<void>().future));

      final probe = _ExitProbe()
        ..start(audio: audio, settleTimeout: const Duration(milliseconds: 250));
      async.elapse(const Duration(milliseconds: 250));

      expect(probe.kills, <int>[pid]);
      expect(_marks(traceDirectory), contains('settled_timeout'));
    });
  });

  test('hard exits when the audio initialisation never settles', () {
    fakeAsync((async) {
      final audio = AudioInitTracker();
      final initialise = Completer<void>();
      unawaited(audio.start(() => initialise.future));

      final probe = _ExitProbe()..start(audio: audio);
      async.elapse(const Duration(seconds: 3));

      // The request is never answered: the process is terminated instead.
      expect(probe.completed, isFalse);
      expect(probe.response, isNull);
      expect(probe.failedSteps, isEmpty);
      expect(probe.steps, <String>['monitor', 'flush']);
      expect(probe.kills, <int>[pid]);
      expect(probe.exitCodes, isEmpty);
      expect(_marks(traceDirectory), <String>[
        'enter',
        'logged',
        'audio_monitor_stopped',
        'settled_timeout',
        'hard_exit_init_running',
      ]);
    });
  });

  test('hard exits when the audio deinit does not finish', () {
    fakeAsync((async) {
      final probe = _ExitProbe(deinit: () => Completer<void>().future)
        ..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 3));

      expect(probe.completed, isFalse);
      expect(probe.failedSteps, <String>['audio deinit']);
      // The bounded cleanup flushes the log, then the hard exit flushes again
      // so the trace survives the termination.
      expect(probe.steps, <String>['monitor', 'flush', 'flush']);
      expect(probe.kills, <int>[pid]);
      expect(_marks(traceDirectory), <String>[
        'enter',
        'logged',
        'audio_monitor_stopped',
        'settled',
        'deinit_unfinished',
        'hard_exit_deinit_unfinished',
      ]);
    });
  });

  test('falls back to exit(1) when the termination signal fails', () {
    fakeAsync((async) {
      final probe = _ExitProbe(
        killSucceeds: false,
        deinit: () => Completer<void>().future,
      )..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 3));

      expect(probe.kills, <int>[pid]);
      expect(probe.exitCodes, <int>[1]);
      expect(probe.completed, isFalse);
    });
  });

  test('the watchdog kills the process when a step hangs', () {
    fakeAsync((async) {
      final probe = _ExitProbe(stopMonitor: () => Completer<void>().future)
        ..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 5));

      expect(probe.kills, <int>[pid]);
      expect(probe.exitCodes, isEmpty);
      expect(probe.completed, isFalse);
      expect(_marks(traceDirectory), <String>[
        'enter',
        'logged',
        'fallback_fired',
      ]);
    });
  });

  test('the watchdog falls back to exit(0) when the signal fails', () {
    fakeAsync((async) {
      final probe = _ExitProbe(
        killSucceeds: false,
        stopMonitor: () => Completer<void>().future,
      )..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 5));

      expect(probe.kills, <int>[pid]);
      expect(probe.exitCodes, <int>[0]);
    });
  });

  test('the CI hang switch holds the request until the watchdog fires', () {
    fakeAsync((async) {
      final probe = _ExitProbe()
        ..start(
          audio: AudioInitTracker(),
          environment: const <String, String>{'SSB_RUNNER_TEST_EXIT_HANG': '1'},
        );
      async.elapse(const Duration(seconds: 4));

      expect(probe.completed, isFalse);
      expect(probe.kills, isEmpty);
      expect(probe.steps, isEmpty);

      async.elapse(const Duration(seconds: 2));

      expect(probe.kills, <int>[pid]);
      expect(probe.steps, isEmpty);
      expect(_marks(traceDirectory), <String>['enter', 'fallback_fired']);
    });
  });

  test('a failing log flush is reported but still answers exit', () {
    fakeAsync((async) {
      final probe = _ExitProbe(
        flush: () async => throw StateError('flush failed'),
      )..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 1));

      expect(probe.response, AppExitResponse.exit);
      expect(probe.completed, isTrue);
      // A failing log flush must not turn into a hard exit.
      expect(probe.failedSteps, <String>['log flush']);
      expect(probe.kills, isEmpty);
      expect(probe.exitCodes, isEmpty);
    });
  });

  test('runs without a trace directory', () {
    boot.nativeTraceDirectory = null;

    fakeAsync((async) {
      final probe = _ExitProbe()..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 1));

      expect(probe.response, AppExitResponse.exit);
    });

    expect(traceDirectory.listSync(), isEmpty);
  });

  test('a failing trace write never affects the exit path', () {
    // A file where the trace directory is expected makes the write fail.
    boot.nativeTraceDirectory = (File(
      '${traceDirectory.path}/blocker',
    )..writeAsStringSync('x')).path;

    fakeAsync((async) {
      final probe = _ExitProbe()..start(audio: AudioInitTracker());
      async.elapse(const Duration(seconds: 1));

      expect(probe.response, AppExitResponse.exit);
      expect(probe.completed, isTrue);
    });
  });

  test('installPlatformExitHooks does not invoke the callback', () {
    var calls = 0;

    installPlatformExitHooks(onPageHide: () async => calls++);

    expect(calls, 0);
  });
}
