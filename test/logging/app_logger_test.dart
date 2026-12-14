import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';

void main() {
  test('writes structured records and a context dump to disk', () async {
    final directory = await Directory.systemTemp.createTemp('ssb_logger_test');
    addTearDown(() => directory.delete(recursive: true));

    final appLogger = AppLogger.fileBacked(
      directory: directory.path,
      header: '# session header',
    );
    await appLogger.ready;

    appLogger
      ..info('hello', tag: 'boot', fields: <String, Object?>{'durMs': 7})
      ..debug('before the failure', tag: 'audio')
      ..error('boom', tag: 'crash', error: StateError('nope'));

    await appLogger.flush();

    final logFile = File('${directory.path}/latest.log');
    expect(logFile.existsSync(), isTrue);

    final content = await logFile.readAsString();
    expect(content, contains('# session header'));
    expect(content, contains('msg="hello"'));
    expect(content, contains('durMs=7'));
    expect(content, contains('msg="before the failure"'));
    expect(content, contains('CONTEXT DUMP'));
    expect(content, contains('error: Bad state: nope'));
  });

  test('redacts the home directory from messages and fields', () async {
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return;
    }

    final directory = await Directory.systemTemp.createTemp('ssb_redact_test');
    addTearDown(() => directory.delete(recursive: true));

    final appLogger = AppLogger.fileBacked(
      directory: directory.path,
      header: '# header',
    );
    await appLogger.ready;

    final path = Platform.isWindows ? '$home\\data\\file' : '$home/data/file';
    appLogger.info(
      'reading $path',
      tag: 'io',
      fields: <String, Object?>{'path': path},
    );

    await appLogger.flush();

    final content = await File('${directory.path}/latest.log').readAsString();
    expect(content, contains('~'));
    expect(content, isNot(contains(home)));
  });

  test('console logger renders structured records with the logfmt printer', () {
    final lines = <String>[];

    runZoned(
      () => AppLogger.consoleOnly().warn(
        'disk almost full',
        tag: 'storage',
        fields: <String, Object?>{'pct': 91},
      ),
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );

    final rendered = lines.join('\n');
    expect(rendered, contains('WARN'));
    expect(rendered, contains('storage'));
    expect(rendered, contains('msg="disk almost full"'));
    expect(rendered, contains('pct=91'));
    expect(rendered, isNot(contains("Instance of 'LogMessage'")));
  });

  test(
    'writes INFO milestone records immediately without waiting for flush',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ssb_immediate_info_test',
      );
      addTearDown(() => directory.delete(recursive: true));

      final appLogger = AppLogger.fileBacked(
        directory: directory.path,
        header: '# session header',
      );
      addTearDown(appLogger.flush);
      await appLogger.ready;

      appLogger.info(
        'Training started',
        tag: 'contest',
        fields: const <String, Object?>{'mode': 'pileup'},
      );

      // Allow the underlying IOSink write to reach the file without waiting for
      // the 2-second periodic buffer flush timer or calling appLogger.flush().
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final content = await File('${directory.path}/latest.log').readAsString();
      expect(content, contains('msg="Training started"'));
      expect(content, contains('mode="pileup"'));
    },
  );

  test('memoryBacked replays pre-frame records into the diagnostic ring', () {
    final buffered = AppLogger.buffered()
      ..info('pre frame one', tag: 'boot')
      ..debug('pre frame two', tag: 'boot');

    final pending = buffered.bufferedEvents;
    expect(pending, hasLength(2));

    final replayed = AppLogger.memoryBacked(pending: pending);
    final lines = replayed.diagnosticLines;

    expect(lines, hasLength(2));
    expect(lines.first, contains('msg="pre frame one"'));
    expect(lines.last, contains('msg="pre frame two"'));
    expect(lines.first, contains('INFO'));
  });

  test('setVerbose toggles trace records and logs the new level', () {
    final appLogger = AppLogger.memoryBacked()
      ..setVerbose(verbose: true)
      ..trace('verbose detail', tag: 'boot');

    expect(
      appLogger.diagnosticLines.any(
        (line) =>
            line.contains('TRACE') && line.contains('msg="verbose detail"'),
      ),
      isTrue,
    );
    expect(
      appLogger.diagnosticLines.any(
        (line) =>
            line.contains('msg="log level updated"') &&
            line.contains('verbose=true') &&
            line.contains('level="trace"'),
      ),
      isTrue,
    );

    appLogger.setVerbose(verbose: false);
    final before = appLogger.diagnosticLines.length;
    appLogger.trace('after reset', tag: 'boot');

    expect(appLogger.diagnosticLines, hasLength(before));
    expect(
      appLogger.diagnosticLines.any((line) => line.contains('after reset')),
      isFalse,
    );
    expect(appLogger.diagnosticLines.last, contains('level="debug"'));
  });

  test('keeps the context ring intact when there is no file sink', () {
    final appLogger = AppLogger.memoryBacked()
      ..error('boom', tag: 'crash', error: StateError('nope'));

    expect(appLogger.diagnosticLines.first, contains('msg="boom"'));
    expect(
      appLogger.diagnosticLines.any(
        (line) => line.contains('error: Bad state: nope'),
      ),
      isTrue,
    );
    // Nothing was written as a dump because there is no file to dump into.
    expect(
      appLogger.diagnosticLines.any((line) => line.contains('CONTEXT DUMP')),
      isFalse,
    );
  });

  test('redacts home directories inside nested maps and iterables', () async {
    final directory = await Directory.systemTemp.createTemp(
      'ssb_nested_redact_test',
    );
    addTearDown(() => directory.delete(recursive: true));

    final appLogger = AppLogger.fileBacked(
      directory: directory.path,
      header: '# header',
    );
    await appLogger.ready;

    appLogger.info(
      'nested fields',
      tag: 'io',
      fields: <String, Object?>{
        'nested': <String, Object?>{
          'path': '/Users/someone/secret',
          'count': 3,
        },
        'list': <Object?>['/home/someone/a', 7, null],
      },
    );

    await appLogger.flush();
    // A second flush must be harmless.
    await appLogger.flush();

    final content = await File('${directory.path}/latest.log').readAsString();

    expect(content, contains('~/secret'));
    expect(content, contains('~/a'));
    expect(content, isNot(contains('someone')));
    expect(content, contains('count: 3'));
  });

  test('routes captured print output into the log exactly once', () {
    final previous = log;
    final recorder = AppLogger.memoryBacked();
    installLogger(recorder);
    addTearDown(() => installLogger(previous));

    runZoned(() {
      debugPrint('plugin chatter');
      debugPrint('second line');
    }, zoneSpecification: appZoneSpecification());

    final stdoutLines = recorder.diagnosticLines
        .where((line) => line.contains(' stdout'))
        .toList();

    // The console mirror is suppressed, so each print yields one record.
    expect(stdoutLines, hasLength(2));
    expect(stdoutLines.first, contains('msg="plugin chatter"'));
    expect(stdoutLines.first, contains('DEBUG'));
    expect(stdoutLines.last, contains('msg="second line"'));
  });

  test('consoleOnly logger exposes no buffered records', () {
    final appLogger = AppLogger.consoleOnly();

    expect(appLogger.diagnosticLines, isEmpty);
    expect(appLogger.bufferedEvents, isEmpty);
  });
}
