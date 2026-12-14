import 'dart:async';

import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:catcher_2/model/report_mode.dart';
import 'package:flutter/widgets.dart';
import 'package:ssb_runner/platform/crash/crash_report_model.dart';

/// Everything the crash page needs to render one report.
class CrashReportPageRequest {
  const new({
    required this.report,
    required this.canSendReport,
    required this.onSendReport,
    required this.onClose,
  });

  final CrashReportModel report;
  final bool canSendReport;
  final VoidCallback onSendReport;
  final VoidCallback onClose;
}

/// Shows the crash page and completes once it closed; the UI layer supplies it
/// so this file stays free of `lib/ui/` imports.
typedef CrashReportPresenter = Future<void> Function(
  BuildContext context,
  CrashReportPageRequest request,
);

/// Release report mode that shows a full error page with recovery actions
/// instead of Catcher2's bare default page.
class CrashReportMode extends ReportMode {
  new({required this.canSendReport, required this.presenter, this.onReport});

  /// Whether the build can publish the report to the issue tracker.
  final bool canSendReport;

  /// Renders the page once the mode decided to show it.
  final CrashReportPresenter presenter;

  /// Called as soon as a report reaches the mode, before the page opens, so
  /// the crash is persisted independently of what the user does next.
  final void Function(Report report)? onReport;

  bool _pageVisible = false;

  @override
  void requestAction(Report report, BuildContext? context) {
    onReport?.call(report);

    if (context == null || _pageVisible) {
      return;
    }

    // Catcher2 can raise errors during a build, when pushing a route is not
    // allowed yet.
    _pageVisible = true;
    unawaited(
      Future<void>.delayed(Duration.zero, () async {
        if (!context.mounted) {
          _pageVisible = false;
          return;
        }

        await presenter(context, _requestFor(report));
        _pageVisible = false;
      }),
    );
  }

  CrashReportPageRequest _requestFor(Report report) {
    return CrashReportPageRequest(
      report: CrashReportModel(
        error: report.error as Object?,
        errorDetailsException: report.errorDetails?.exception,
      ),
      canSendReport: canSendReport,
      onSendReport: () => onActionConfirmed(report),
      onClose: () => onActionRejected(report),
    );
  }

  @override
  bool isContextRequired() => true;

  @override
  List<PlatformType> getSupportedPlatforms() => PlatformType.values;
}
