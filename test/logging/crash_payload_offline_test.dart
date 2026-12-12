import 'dart:io';

import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/crash_payload.dart';
import 'package:ssb_runner/logging/log_location.dart';
import 'package:ssb_runner/logging/log_session.dart';

const String _stack =
    '#0      main.<anonymous closure> (file:///app/run.dart:12:5)\n'
    '#1      _rootRun (dart:async/zone.dart:1399:13)';

Report _report() => Report(
  StateError('boom'),
  _stack,
  DateTime.utc(2026, 12, 12, 10, 30),
  <String, dynamic>{'arch': 'arm64'},
  <String, dynamic>{'locale': 'en'},
  <String, dynamic>{},
  null,
  PlatformType.macOS,
  null,
);

/// `PackageInfo` caches the first successful read for the whole isolate, so the
/// "plugin unavailable" path of the crash payload lives in its own file: no test
/// here installs mock metadata.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('payload falls back to unknown metadata without package info', () async {
    final directory = await Directory.systemTemp.createTemp('ssb_payload_off');
    addTearDown(() => directory.delete(recursive: true));
    await File('${directory.path}/latest.log').writeAsString(
      '# app=ssb_runner version=0.4.0+400002\n'
      '2026-12-12T10:00:00.000Z INFO  app       msg="offline line"\n',
    );
    LogSession.location = LogLocation(path: directory.path, fallbackIndex: 0);
    LogSession.headerLines = const <String>['os=test-os'];
    addTearDown(() {
      LogSession.location = null;
      LogSession.headerLines = const <String>[];
    });

    final payload = await buildCrashIssuePayload(_report());

    expect(
      payload.title,
      '[crash] StateError · unknown · macOS · main.<anonymous closure>',
    );
    expect(payload.body, contains('**Version:** `unknown`'));
    expect(payload.body, contains('offline line'));

    final web = await buildWebCrashPayload(_report());

    expect(web['version'], 'unknown');
    expect(web['build'], '');
    expect(
      web['fingerprint'],
      fingerprintFor(
        errorType: 'StateError',
        stack: _stack,
        version: 'unknown+',
      ),
    );
  });
}
