import 'package:catcher_2/handlers/console_handler.dart';
import 'package:catcher_2/model/catcher_2_options.dart';
import 'package:catcher_2/model/report.dart';
import 'package:catcher_2/model/report_handler.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/crash_issue_reporter.dart';
import 'package:ssb_runner/platform/crash/crash_report_mode.dart';
import 'package:ssb_runner/ui/crash_report_page.dart';
import 'package:toastification/toastification.dart';

/// Builds the Catcher2 configurations used for debug and release builds.
///
/// Both builds show the same full-screen [CrashReportPage] and log the report
/// to the shared log file as soon as the page opens, so unhandled exceptions
/// and ordinary progress records end up interleaved in a single timeline.
/// Only release builds can file the accepted report as a GitHub issue through
/// [CrashIssueReporter], and only when a build token is configured.
///
/// Synchronous on purpose: it does no IO and is called from `main()` before the
/// first frame, where an `await` would only hand control back to the event loop.
(Catcher2Options, Catcher2Options) initErrorHandling() {
  final issueReporter = CrashIssueReporter(onResult: _showReportResult);

  final debugOptions = _buildOptions(
    canSendReport: false,
    handlers: <ReportHandler>[ConsoleHandler()],
  );

  final releaseOptions = _buildOptions(
    canSendReport: crashIssueReportingEnabled,
    handlers: <ReportHandler>[issueReporter],
  );

  log.info('error handling ready', tag: 'crash');

  return (debugOptions, releaseOptions);
}

Catcher2Options _buildOptions({
  required bool canSendReport,
  required List<ReportHandler> handlers,
}) {
  return Catcher2Options(
    CrashReportMode(
      canSendReport: canSendReport,
      presenter: presentCrashReportPage,
      onReport: _logCrashReport,
    ),
    handlers,
    handlerTimeout: 30000,
    filterFunction: _shouldReport,
  );
}

/// Pushes the crash page on the root navigator.
///
/// The mode itself lives in `lib/platform/crash/`, so the material route is
/// built here, where the UI factory is allowed to be referenced.
Future<void> presentCrashReportPage(
  BuildContext context,
  CrashReportPageRequest request,
) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (context) => buildCrashReportPage(context, request),
    ),
  );
}

/// Framework diagnostics that describe a debug-only warning rather than a
/// failure the user could act on. They are kept in the log and dropped before
/// the report page, so a recovered assertion cannot block startup.
const List<String> _ignoredFrameworkDiagnosticPrefixes = <String>[
  // `BindingBase.debugCheckZone`, reported when `runApp` runs in another zone
  // than the one that initialised the binding.
  'Zone mismatch.',
];

/// Catcher2 filter: `true` keeps the report.
bool _shouldReport(Report report) {
  final error = report.error;
  if (error is! FlutterError) {
    return true;
  }

  final message = error.toString();
  final ignored = _ignoredFrameworkDiagnosticPrefixes.any(message.startsWith);
  if (!ignored) {
    return true;
  }

  final stackTrace = report.stackTrace;
  log.warn(
    'framework diagnostic ignored',
    tag: 'crash',
    fields: <String, Object?>{'summary': message.split('\n').first},
    error: CaughtError(error, stackTrace is StackTrace ? stackTrace : null),
  );
  return false;
}

/// Writes the report into the shared log so the crash survives dismissal and
/// is included in copied/exported diagnostics.
void _logCrashReport(Report report) {
  final stackTrace = report.stackTrace;
  final details = report.errorDetails;

  log.error(
    'Unhandled error',
    tag: 'crash',
    fields: <String, Object?>{
      'error_type': '${report.error.runtimeType}',
      'platform': '${report.platformType}',
      'device': safeDeviceParameters(report.deviceParameters),
      'application': report.applicationParameters,
      // Layout errors (e.g. RenderFlex overflow) carry no stack trace; the
      // widget/file that caused them only lives in the details diagnostics
      // (debugCreator). Without it a report cannot be traced to the widget
      // that overflowed. Debug only: the creator chain is unavailable in
      // release anyway and its dump would bloat the report.
      if (kDebugMode && details != null) 'error_details': details.toString(),
    },
    error: CaughtError(
      report.error,
      stackTrace is StackTrace ? stackTrace : null,
    ),
  );
}

/// Feedback shown after the report page has already closed.
void _showReportResult(CrashReportOutcome outcome, Uri? issueUrl) {
  if (outcome == CrashReportOutcome.disabled) {
    return;
  }

  final l10n = AppL10n.current;
  final failed = outcome == CrashReportOutcome.failed;
  final Widget? description;
  if (failed) {
    description = Text(l10n.crashReportManualLogs);
  } else if (issueUrl != null) {
    description = Text(issueUrl.toString());
  } else {
    description = null;
  }

  toastification.show(
    title: Text(switch (outcome) {
      CrashReportOutcome.created => l10n.crashReportSubmitted,
      CrashReportOutcome.duplicate => l10n.crashReportDuplicate,
      CrashReportOutcome.failed => l10n.crashReportFailed,
      CrashReportOutcome.disabled => '',
    }),
    description: description,
    type: failed ? ToastificationType.warning : ToastificationType.success,
    style: ToastificationStyle.fillColored,
    autoCloseDuration: Duration(seconds: failed ? 6 : 5),
  );
}

/// Exposes the Catcher2 filter to tests.
@visibleForTesting
bool shouldReportCrashForTesting(Report report) => _shouldReport(report);

/// Exposes the crash logging callback to tests.
@visibleForTesting
void logCrashReportForTesting(Report report) => _logCrashReport(report);

/// Exposes the post-report feedback callback to tests.
@visibleForTesting
void showCrashReportResultForTesting(
  CrashReportOutcome outcome,
  Uri? issueUrl,
) => _showReportResult(outcome, issueUrl);
