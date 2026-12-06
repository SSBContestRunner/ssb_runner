import 'dart:async';

import 'package:catcher_2/catcher_2.dart';
import 'package:catcher_2/model/platform_type.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/crash/crash_verification.dart';
import 'package:ssb_runner/platform/crash/crash_verification_token.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';

/// Release report mode that shows a full error page with recovery actions
/// instead of Catcher2's bare default page.
class CrashReportMode extends ReportMode {
  CrashReportMode({required this.canSendReport, this.onReport});

  /// Whether the build can publish the report to the issue tracker.
  final bool canSendReport;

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

        await Navigator.of(context, rootNavigator: true).push<void>(
          MaterialPageRoute<void>(
            builder: (context) => CrashReportPage(
              report: report,
              canSendReport: canSendReport,
              onSendReport: () => onActionConfirmed(report),
              onClose: () => onActionRejected(report),
            ),
          ),
        );
        _pageVisible = false;
      }),
    );
  }

  @override
  bool isContextRequired() => true;

  @override
  List<PlatformType> getSupportedPlatforms() => PlatformType.values;
}

/// Builder override for rendering the verification challenge in tests.
typedef CrashVerificationBuilder =
    Widget Function(
      BuildContext context,
      ValueChanged<String?> onTokenChanged,
    );

/// Full-screen error page shown when an unhandled error reaches Catcher2.
class CrashReportPage extends StatefulWidget {
  const CrashReportPage({
    required this.report,
    required this.canSendReport,
    required this.onSendReport,
    required this.onClose,
    this.verificationRequired,
    this.verificationBuilder,
    super.key,
  });

  final Report report;
  final bool canSendReport;
  final VoidCallback onSendReport;
  final VoidCallback onClose;

  /// Overrides [crashVerificationRequired] in tests.
  final bool? verificationRequired;

  /// Overrides [CrashVerificationWidget] in tests.
  final CrashVerificationBuilder? verificationBuilder;

  @override
  State<CrashReportPage> createState() => _CrashReportPageState();
}

class _CrashReportPageState extends State<CrashReportPage> {
  String? _verificationToken;
  bool _submitted = false;

  bool get _requiresVerification =>
      widget.canSendReport &&
      (widget.verificationRequired ?? crashVerificationRequired);

  bool get _canSubmit {
    if (!widget.canSendReport) {
      return false;
    }
    if (!_requiresVerification) {
      return true;
    }
    final token = _verificationToken;
    return token != null && token.isNotEmpty;
  }

  @override
  void dispose() {
    if (!_submitted) {
      clearPendingCrashVerificationToken();
    }
    super.dispose();
  }

  void _onTokenChanged(String? token) {
    final normalized = token?.trim();
    final next = (normalized == null || normalized.isEmpty) ? null : normalized;
    if (_verificationToken == next) {
      return;
    }
    setState(() => _verificationToken = next);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final error = widget.report.error ?? widget.report.errorDetails?.exception;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    l10n.crashTitle,
                    style: textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.crashDescription,
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(
                      error?.toString() ?? l10n.unknownError,
                      style: textTheme.bodySmall,
                    ),
                  ),
                  if (_requiresVerification) ...[
                    const SizedBox(height: 20),
                    widget.verificationBuilder != null
                        ? widget.verificationBuilder!(context, _onTokenChanged)
                        : CrashVerificationWidget(
                            onTokenChanged: _onTokenChanged,
                          ),
                  ],
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      if (widget.canSendReport)
                        FilledButton.icon(
                          onPressed: _canSubmit
                              ? () => _sendReport(context)
                              : null,
                          icon: const Icon(Icons.upload_file),
                          label: Text(l10n.sendReport),
                        ),
                      FilledButton.tonalIcon(
                        onPressed: () => exportDiagnosticArchive(context),
                        icon: const Icon(Icons.download),
                        label: Text(l10n.exportLogs),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => copyDiagnosticSummary(context),
                        icon: const Icon(Icons.copy),
                        label: Text(l10n.copyDiagnostics),
                      ),
                      TextButton(
                        onPressed: () => _close(context),
                        child: Text(l10n.close),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _sendReport(BuildContext context) {
    if (!_canSubmit) {
      return;
    }
    _submitted = true;
    setPendingCrashVerificationToken(_verificationToken);
    _verificationToken = null;
    widget.onSendReport();
    Navigator.of(context, rootNavigator: true).pop();
  }

  void _close(BuildContext context) {
    _verificationToken = null;
    clearPendingCrashVerificationToken();
    widget.onClose();
    Navigator.of(context, rootNavigator: true).pop();
  }
}
