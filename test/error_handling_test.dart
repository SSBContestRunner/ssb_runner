import 'package:catcher_2/handlers/console_handler.dart';
import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/error_handling.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/crash_issue_reporter.dart';
import 'package:ssb_runner/platform/crash/crash_report_mode.dart';
import 'package:toastification/toastification.dart';

Report _report(
  Object error, {
  Object? stackTrace,
  FlutterErrorDetails? errorDetails,
  Map<String, dynamic> deviceParameters = const <String, dynamic>{},
  Map<String, dynamic> applicationParameters = const <String, dynamic>{},
}) {
  return Report(
    error,
    stackTrace,
    DateTime.utc(2026, 12, 12),
    deviceParameters,
    applicationParameters,
    const <String, dynamic>{},
    errorDetails,
    PlatformType.macOS,
    null,
  );
}

void _installMemoryLogger() {
  final previous = log;
  installLogger(AppLogger.memoryBacked());
  addTearDown(() => installLogger(previous));
}

String _loggedLines() => log.diagnosticLines.join('\n');

Future<void> _pumpToastHost(WidgetTester tester) async {
  await tester.pumpWidget(
    const ToastificationWrapper(
      child: MaterialApp(home: Scaffold(body: SizedBox.shrink())),
    ),
  );
  await tester.pump();
}

Iterable<ToastificationItem> _visibleToasts() =>
    toastification.managers.values.expand((manager) => manager.notifications);

/// The toast overlay keeps its entry offstage until the entrance animation
/// finishes, so the finders must look past the offstage flag.
Finder toastText(String data) => find.text(data, skipOffstage: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  test('builds debug and release options', () {
    final (debugOptions, releaseOptions) = initErrorHandling();

    expect(debugOptions.reportMode, isA<CrashReportMode>());
    expect(releaseOptions.reportMode, isA<CrashReportMode>());
    expect((debugOptions.reportMode as CrashReportMode).canSendReport, isFalse);
    expect(
      (releaseOptions.reportMode as CrashReportMode).canSendReport,
      crashIssueReportingEnabled,
    );
    expect(debugOptions.handlers.whereType<ConsoleHandler>(), hasLength(1));
    expect(debugOptions.handlers.whereType<CrashIssueReporter>(), isEmpty);
    expect(
      releaseOptions.handlers.whereType<CrashIssueReporter>(),
      hasLength(1),
    );
    expect(debugOptions.handlerTimeout, 30000);
    expect(debugOptions.filterFunction, isNotNull);
    expect(releaseOptions.filterFunction, isNotNull);
  });

  group('shouldReportCrashForTesting', () {
    test('keeps ordinary errors', () {
      expect(shouldReportCrashForTesting(_report(StateError('boom'))), isTrue);
      expect(
        shouldReportCrashForTesting(
          _report(FlutterError('ordinary assertion')),
        ),
        isTrue,
      );
    });

    test('drops the zone mismatch diagnostic and logs it', () {
      _installMemoryLogger();

      final ignored = shouldReportCrashForTesting(
        _report(
          FlutterError('Zone mismatch. debugCheckZone'),
          stackTrace: StackTrace.current,
        ),
      );

      expect(ignored, isFalse);
      expect(_loggedLines(), contains('msg="framework diagnostic ignored"'));
      expect(_loggedLines(), contains('Zone mismatch. debugCheckZone'));
    });

    test('tolerates a report without a usable stack trace', () {
      _installMemoryLogger();

      expect(
        shouldReportCrashForTesting(
          _report(FlutterError('Zone mismatch.'), stackTrace: 'text stack'),
        ),
        isFalse,
      );
      expect(_loggedLines(), contains('msg="framework diagnostic ignored"'));
    });
  });

  group('logCrashReportForTesting', () {
    test('writes the report fields and the debug details', () {
      _installMemoryLogger();

      logCrashReportForTesting(
        _report(
          StateError('boom'),
          stackTrace: StackTrace.current,
          errorDetails: FlutterErrorDetails(
            exception: FlutterError('overflow'),
          ),
          deviceParameters: const <String, dynamic>{'model': 'test-device'},
          applicationParameters: const <String, dynamic>{'app': 'ssb_runner'},
        ),
      );

      final lines = _loggedLines();
      expect(lines, contains('msg="Unhandled error"'));
      expect(lines, contains('error_type="StateError"'));
      expect(lines, contains('platform="PlatformType.macOS"'));
      expect(lines, contains('device='));
      expect(lines, contains('test-device'));
      expect(lines, contains('application='));
      expect(lines, contains('ssb_runner'));
      // kDebugMode is true under `flutter test`, so the details are included.
      expect(lines, contains('error_details='));
      expect(lines, contains('overflow'));
      expect(lines, contains('error: Bad state: boom'));
    });

    test('omits the details when there are none', () {
      _installMemoryLogger();

      logCrashReportForTesting(
        _report(StateError('boom'), stackTrace: StackTrace.current),
      );

      expect(_loggedLines(), contains('msg="Unhandled error"'));
      expect(_loggedLines(), isNot(contains('error_details')));
    });

    test('tolerates a report without a usable stack trace', () {
      _installMemoryLogger();

      logCrashReportForTesting(_report(StateError('boom'), stackTrace: 'text'));

      expect(_loggedLines(), contains('msg="Unhandled error"'));
      expect(_loggedLines(), isNot(contains('    text')));
    });
  });

  group('showCrashReportResultForTesting', () {
    testWidgets('stays silent when reporting is disabled', (tester) async {
      await _pumpToastHost(tester);

      showCrashReportResultForTesting(CrashReportOutcome.disabled, null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(_visibleToasts(), isEmpty);
      expect(toastText('Crash report submitted'), findsNothing);
    });

    testWidgets('shows the submitted issue url', (tester) async {
      await _pumpToastHost(tester);
      final issueUrl = Uri.parse(
        'https://github.com/SSBContestRunner/ssb_runner/issues/42',
      );

      showCrashReportResultForTesting(CrashReportOutcome.created, issueUrl);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(toastText('Crash report submitted'), findsOneWidget);
      expect(toastText(issueUrl.toString()), findsOneWidget);
      expect(_visibleToasts(), hasLength(1));

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('reports a duplicate submission', (tester) async {
      await _pumpToastHost(tester);

      showCrashReportResultForTesting(CrashReportOutcome.duplicate, null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        toastText('Crash report added to an existing issue'),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('warns and points at the manual log export on failure', (
      tester,
    ) async {
      await _pumpToastHost(tester);

      showCrashReportResultForTesting(CrashReportOutcome.failed, null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(toastText('Crash report could not be sent'), findsOneWidget);
      expect(
        toastText('Export logs from Settings and attach them manually.'),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });
  });
}
