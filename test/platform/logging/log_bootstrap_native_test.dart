import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/logging/boot_trace_reader.dart';
import 'package:ssb_runner/logging/log_paths.dart';
import 'package:ssb_runner/logging/log_session.dart';
import 'package:ssb_runner/logging/logging_bootstrap.dart';
import 'package:ssb_runner/platform/logging/log_bootstrap.dart';

import '../../helpers/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory support;
  late Directory traces;
  late AppLogger previousLogger;
  late String? previousTraceDirectory;
  late LogLocation? previousLocation;
  late List<String> previousHeaderLines;
  late String? previousVersion;
  late String? previousBuildNumber;

  Directory createTempDirectory(String prefix) {
    final directory = Directory.systemTemp.createTempSync(prefix);
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    return directory;
  }

  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'SSB Runner',
      packageName: 'ssb_runner',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );

    root = createTempDirectory('ssb_log_bootstrap');
    support = Directory('${root.path}/support');
    traces = Directory('${root.path}/traces')..createSync(recursive: true);
    installFakePathProvider(
      supportPath: support.path,
      temporaryPath: '${root.path}/temp',
    );

    previousLogger = log;
    previousTraceDirectory = boot.nativeTraceDirectory;
    previousLocation = LogSession.location;
    previousHeaderLines = LogSession.headerLines;
    previousVersion = AppInfo.version;
    previousBuildNumber = AppInfo.buildNumber;
    boot.nativeTraceDirectory = null;

    addTearDown(() async {
      await log.flush();
      installLogger(previousLogger);
      boot.nativeTraceDirectory = previousTraceDirectory;
      LogSession.location = previousLocation;
      LogSession.headerLines = previousHeaderLines;
      AppInfo.version = previousVersion;
      AppInfo.buildNumber = previousBuildNumber;
    });
  });

  File logFile() => File('${support.path}/log/latest.log');

  Future<String> readLogFile() async {
    await log.flush();
    final file = logFile();
    expect(file.existsSync(), isTrue, reason: 'the file sink must exist');
    return await file.readAsString();
  }

  File writeBootTrace(String content) {
    return File(bootTraceFilePath(traces.path))..writeAsStringSync(content);
  }

  test('installs the file logger and writes the session header', () async {
    await installPlatformLogging();

    final content = await readLogFile();

    expect(content, contains('# app=ssb_runner version=1.2.3+45'));
    expect(content, contains('# runtime=native'));
    expect(content, contains('# log_dir='));
    expect(content, contains('fallback_index=0'));
    expect(content, contains('msg="log sink upgraded"'));
    expect(content, contains('msg="log directory resolved"'));

    expect(LogSession.location?.path, '${support.path}/log');
    expect(LogSession.location?.fallbackIndex, 0);
    expect(LogSession.headerLines.first, 'app=ssb_runner version=1.2.3+45');
    expect(AppInfo.version, '1.2.3');
    expect(AppInfo.buildNumber, '45');
  });

  test('records that no native trace directory was passed', () async {
    await installPlatformLogging();

    final content = await readLogFile();

    expect(content, contains('msg="boot trace unavailable"'));
    expect(content, contains('reason="no-arg"'));
  });

  test('writes a Dart-only timeline without a native trace', () async {
    boot
      ..start()
      ..markFirstFrame();

    await installPlatformLogging();

    final content = await readLogFile();

    expect(content, contains('msg="boot timeline"'));
    expect(content, matches(RegExp(r'main_to_first_frame_ms=\d+')));
    // Everything the native timeline owns stays absent instead of becoming a
    // fake zero, so the record cannot be mistaken for a measured native phase.
    expect(content, isNot(contains('native_state=')));
    expect(content, isNot(contains('native_timeout=')));
    expect(content, isNot(contains('dart_stalled=')));
    expect(content, isNot(contains('process_to_first_frame_ms=')));
    expect(content, isNot(contains('entry_to_shown_ms=')));
    expect(content, isNot(contains('window_us=')));
    expect(content, isNot(contains('first_frame_us=')));
  });

  test('records a missing native trace file', () async {
    boot.nativeTraceDirectory = traces.path;

    await installPlatformLogging();

    final content = await readLogFile();

    expect(content, contains('msg="boot trace unavailable"'));
    expect(content, contains('reason="missing"'));
    expect(File(bootTraceFilePath(traces.path)).existsSync(), isFalse);
  });

  test('merges a shown native trace into one timeline record', () async {
    boot.nativeTraceDirectory = traces.path;
    final entryUtcMs = DateTime.now().millisecondsSinceEpoch;
    final trace = writeBootTrace(
      'state=shown entry_utc_ms=$entryUtcMs elapsed_us=1200 window_us=100 '
      'controller_us=200 plugins_us=300 first_frame_us=400\n',
    );

    await installPlatformLogging();

    final content = await readLogFile();

    expect(content, contains('msg="boot timeline"'));
    expect(content, contains('native_state="shown"'));
    expect(content, contains('window_us=100'));
    expect(content, contains('first_frame_us=400'));
    expect(trace.existsSync(), isFalse);
  });

  test('re-reads a non-shown trace after the settle delay', () async {
    boot.nativeTraceDirectory = traces.path;
    final trace = writeBootTrace('state=entry elapsed_us=900\n');

    await installPlatformLogging(bootTraceSettleDelay: Duration.zero);
    await waitForDeletion(trace);

    expect(trace.existsSync(), isFalse);
    final content = await readLogFile();
    expect(content, contains('msg="boot timeline"'));
    expect(content, contains('native_state="entry"'));
  });

  test('warns about a native timeout and a stalled Dart isolate', () async {
    boot.nativeTraceDirectory = traces.path;
    final entryUtcMs = DateTime.now().millisecondsSinceEpoch;
    writeBootTrace(
      'state=entry entry_utc_ms=$entryUtcMs elapsed_us=100\n'
      'state=timeout phase=plugins elapsed_us=200\n'
      'state=dart_stalled dart_phase=booting dart_step=3 dart_gap_ms=900 '
      'elapsed_us=300\n'
      'state=shown elapsed_us=400\n',
    );

    await installPlatformLogging();

    final content = await readLogFile();

    expect(content, contains('msg="boot timeline"'));
    expect(content, contains('msg="native startup timeout"'));
    expect(content, contains('last_phase="plugins"'));
    expect(content, contains('msg="dart startup stalled"'));
    expect(content, contains('phase="booting"'));
    expect(content, contains('gap_ms=900'));
  });

  test('logs the runtime and storage probes', () async {
    await installPlatformLogging();

    await probeRuntimeEnvironment();
    await probeStorageRoots();

    final content = await readLogFile();

    expect(content, contains('msg="runtime environment probe"'));
    expect(content, contains('msg="storage probe"'));
  });

  test('bootstrapLoggingAfterFirstFrame installs the logger', () async {
    await bootstrapLoggingAfterFirstFrame();

    expect(logFile().existsSync(), isTrue);
    expect(AppInfo.version, '1.2.3');

    await expectLater(flushLogs(), completes);
  });
}

/// Waits until the boot trace timer has logged and deleted [file].
Future<void> waitForDeletion(File file) async {
  for (var attempt = 0; attempt < 200 && file.existsSync(); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
