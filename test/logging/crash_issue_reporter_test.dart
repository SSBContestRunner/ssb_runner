import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/crash_issue_reporter.dart';

Report _report() => Report(
  StateError('boom'),
  '#0      main (file:///app/run.dart:12:5)',
  DateTime.utc(2026, 12, 12, 10, 30),
  <String, dynamic>{'arch': 'arm64'},
  <String, dynamic>{'locale': 'en'},
  <String, dynamic>{},
  null,
  PlatformType.linux,
  null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLogger recorder;
  late AppLogger previous;

  setUp(() {
    previous = log;
    recorder = AppLogger.memoryBacked();
    installLogger(recorder);
    addTearDown(() => installLogger(previous));
  });

  test('reporting is disabled without a build-time token', () {
    // `flutter test` never passes CRASH_ISSUE_TOKEN, so the transport is off.
    expect(crashIssueReportingEnabled, isFalse);
  });

  test('handle reports the disabled outcome and returns false', () async {
    final outcomes = <CrashReportOutcome>[];
    final uris = <Uri?>[];
    final reporter = CrashIssueReporter(
      onResult: (outcome, issueUrl) {
        outcomes.add(outcome);
        uris.add(issueUrl);
      },
    );

    final accepted = await reporter.handle(_report(), null);

    expect(accepted, isFalse);
    expect(outcomes, <CrashReportOutcome>[CrashReportOutcome.disabled]);
    expect(uris, <Uri?>[null]);
    expect(
      recorder.diagnosticLines.any(
        (line) => line.contains('no build token configured'),
      ),
      isTrue,
    );
  });

  test('a throwing onResult callback never fails the handle call', () async {
    var calls = 0;
    final reporter = CrashIssueReporter(
      onResult: (outcome, issueUrl) {
        calls++;
        throw StateError('feedback exploded');
      },
    );

    final accepted = await reporter.handle(_report(), null);

    expect(calls, 1);
    expect(accepted, isFalse);
  });

  test('handle works without an onResult callback', () async {
    final reporter = CrashIssueReporter();

    expect(reporter.onResult, isNull);
    expect(await reporter.handle(_report(), null), isFalse);
  });

  test('supports every catcher platform', () {
    expect(CrashIssueReporter().getSupportedPlatforms(), PlatformType.values);
  });
}
