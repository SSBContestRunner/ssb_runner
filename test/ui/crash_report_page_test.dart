import 'package:catcher_2/mode/report_mode_action_confirmed.dart';
import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/error_handling.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/crash_issue_reporter.dart';
import 'package:ssb_runner/platform/crash/crash_report_mode.dart';
import 'package:ssb_runner/platform/crash/crash_report_model.dart';
import 'package:ssb_runner/platform/crash/crash_verification_token.dart';
import 'package:ssb_runner/ui/crash_report_page.dart';

void main() {
  test('debug and release both show the crash page', () async {
    final (debugOptions, releaseOptions) = initErrorHandling();

    expect(debugOptions.reportMode, isA<CrashReportMode>());
    expect(releaseOptions.reportMode, isA<CrashReportMode>());
    // Only release builds may publish the report as a GitHub issue.
    expect((debugOptions.reportMode as CrashReportMode).canSendReport, isFalse);
    expect(debugOptions.handlers.whereType<CrashIssueReporter>(), isEmpty);
  });

  testWidgets('shows the crash details and diagnostics actions', (
    tester,
  ) async {
    await _openPage(tester);

    expect(find.text('SSB Runner hit an unexpected error'), findsOneWidget);
    expect(find.textContaining('boom'), findsOneWidget);
    expect(find.text('Send report'), findsOneWidget);
    expect(find.text('Export logs'), findsOneWidget);
    expect(find.text('Copy diagnostics'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets('hides report submission when the build cannot send', (
    tester,
  ) async {
    await _openPage(tester, canSendReport: false);

    expect(find.text('Send report'), findsNothing);
    expect(find.text('Export logs'), findsOneWidget);
    expect(find.text('Copy diagnostics'), findsOneWidget);
  });

  testWidgets('confirming the report closes the page', (tester) async {
    var sent = 0;
    var closed = 0;

    await _openPage(
      tester,
      onSendReport: () => sent++,
      onClose: () => closed++,
    );

    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();

    expect(sent, 1);
    expect(closed, 0);
    expect(find.text('SSB Runner hit an unexpected error'), findsNothing);
  });

  testWidgets('closing the page rejects the report', (tester) async {
    var sent = 0;
    var closed = 0;

    await _openPage(
      tester,
      onSendReport: () => sent++,
      onClose: () => closed++,
    );

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(sent, 0);
    expect(closed, 1);
    expect(find.text('SSB Runner hit an unexpected error'), findsNothing);
  });

  testWidgets('report mode logs the report and opens a single page', (
    tester,
  ) async {
    final action = _RecordingAction();
    final reports = <Report>[];
    final mode = CrashReportMode(
      canSendReport: true,
      presenter: presentCrashReportPage,
      onReport: reports.add,
    )..reportModeAction = action;

    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (builderContext) {
            context = builderContext;
            return const Scaffold(body: Text('main'));
          },
        ),
      ),
    );

    mode.requestAction(_catcherReport(), context);
    await tester.pumpAndSettle();

    expect(reports, hasLength(1));
    expect(find.text('SSB Runner hit an unexpected error'), findsOneWidget);

    // A second error while the page is visible must still be logged, but it
    // must not stack another page on top.
    mode.requestAction(_catcherReport('second'), context);
    await tester.pumpAndSettle();

    expect(reports, hasLength(2));
    expect(find.text('SSB Runner hit an unexpected error'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(action.rejected, 1);
    expect(action.confirmed, 0);
    expect(find.text('main'), findsOneWidget);
  });

  testWidgets('report mode confirms the report through Catcher2', (
    tester,
  ) async {
    final action = _RecordingAction();
    final mode = CrashReportMode(
      canSendReport: true,
      presenter: presentCrashReportPage,
    )..reportModeAction = action;

    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (builderContext) {
            context = builderContext;
            return const Scaffold(body: Text('main'));
          },
        ),
      ),
    );

    mode.requestAction(_catcherReport(), context);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();

    expect(action.confirmed, 1);
    expect(action.rejected, 0);
    expect(find.text('main'), findsOneWidget);
  });

  test('pending crash verification token is single-use and trimmed', () {
    clearPendingCrashVerificationToken();
    expect(takePendingCrashVerificationToken(), isNull);

    setPendingCrashVerificationToken('   ');
    expect(takePendingCrashVerificationToken(), isNull);

    setPendingCrashVerificationToken('  turnstile-token-123  ');
    expect(takePendingCrashVerificationToken(), 'turnstile-token-123');
    // Second read must return null so tokens are never replayed.
    expect(takePendingCrashVerificationToken(), isNull);

    setPendingCrashVerificationToken('turnstile-token-456');
    clearPendingCrashVerificationToken();
    expect(takePendingCrashVerificationToken(), isNull);
  });

  testWidgets('gates Send report behind verification token when required', (
    tester,
  ) async {
    clearPendingCrashVerificationToken();
    var sent = 0;
    String? capturedToken;
    late ValueChanged<String?> emitToken;

    await _openPage(
      tester,
      verificationRequired: true,
      verificationBuilder: (context, onTokenChanged) {
        emitToken = onTokenChanged;
        return const Text('turnstile-placeholder');
      },
      onSendReport: () {
        sent++;
        capturedToken = takePendingCrashVerificationToken();
      },
    );

    expect(find.text('turnstile-placeholder'), findsOneWidget);

    // Button is disabled before verification completes.
    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();
    expect(sent, 0);
    expect(find.text('SSB Runner hit an unexpected error'), findsOneWidget);

    // Emitting a token enables submission; expiring disables it again.
    emitToken('fresh-token-1');
    await tester.pump();
    emitToken(null);
    await tester.pump();

    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();
    expect(sent, 0);

    // Fresh token allows submitting once and hands the token to the reporter.
    emitToken('fresh-token-2');
    await tester.pump();

    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();

    expect(sent, 1);
    expect(capturedToken, 'fresh-token-2');
    expect(takePendingCrashVerificationToken(), isNull);
    expect(find.text('SSB Runner hit an unexpected error'), findsNothing);
  });

  testWidgets('closing the page clears any unused verification token', (
    tester,
  ) async {
    setPendingCrashVerificationToken('stale-token');
    late ValueChanged<String?> emitToken;

    await _openPage(
      tester,
      verificationRequired: true,
      verificationBuilder: (context, onTokenChanged) {
        emitToken = onTokenChanged;
        return const SizedBox.shrink();
      },
    );

    emitToken('unused-token');
    await tester.pump();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(takePendingCrashVerificationToken(), isNull);
  });

  testWidgets('hides verification widget when build cannot send reports', (
    tester,
  ) async {
    await _openPage(
      tester,
      canSendReport: false,
      verificationRequired: true,
      verificationBuilder: (context, onTokenChanged) =>
          const Text('turnstile-placeholder'),
    );

    expect(find.text('turnstile-placeholder'), findsNothing);
    expect(find.text('Send report'), findsNothing);
  });
}

Future<void> _openPage(
  WidgetTester tester, {
  bool canSendReport = true,
  bool? verificationRequired,
  CrashVerificationBuilder? verificationBuilder,
  VoidCallback? onSendReport,
  VoidCallback? onClose,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (context) => CrashReportPage(
                    report: _report(),
                    actions: CrashReportActions(
                      onSendReport: onSendReport ?? () {},
                      onClose: onClose ?? () {},
                    ),
                    options: CrashReportPageOptions(
                      canSendReport: canSendReport,
                      verificationRequired: verificationRequired,
                      verificationBuilder: verificationBuilder,
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

CrashReportModel _report([String message = 'boom']) {
  return CrashReportModel(error: StateError(message));
}

Report _catcherReport([String message = 'boom']) {
  return Report(
    StateError(message),
    StackTrace.current,
    DateTime.utc(2026, 10, 24),
    const <String, dynamic>{},
    const <String, dynamic>{},
    const <String, dynamic>{},
    null,
    PlatformType.macOS,
    null,
  );
}

class _RecordingAction implements ReportModeAction {
  int confirmed = 0;
  int rejected = 0;

  @override
  void onActionConfirmed(Report report) {
    confirmed++;
  }

  @override
  void onActionRejected(Report report) {
    rejected++;
  }
}
