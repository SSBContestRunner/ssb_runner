import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/crash/crash_report_mode.dart';
import 'package:ssb_runner/platform/crash/crash_report_model.dart';
import 'package:ssb_runner/platform/crash/crash_verification.dart';
import 'package:ssb_runner/platform/crash/crash_verification_token.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';

/// Builds the page requested by [CrashReportMode].
Widget buildCrashReportPage(
  BuildContext context,
  CrashReportPageRequest request,
) {
  return CrashReportPage(
    report: request.report,
    canSendReport: request.canSendReport,
    onSendReport: request.onSendReport,
    onClose: request.onClose,
  );
}

/// Builder override for rendering the verification challenge in tests.
typedef CrashVerificationBuilder = Widget Function(
  BuildContext context,
  ValueChanged<String?> onTokenChanged,
);

/// Full-screen error page shown when an unhandled error reaches Catcher2.
class CrashReportPage extends StatefulWidget {
  const new({
    required this.report,
    required this.canSendReport,
    required this.onSendReport,
    required this.onClose,
    this.verificationRequired,
    this.verificationBuilder,
    super.key,
  });

  final CrashReportModel report;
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
    final error = widget.report.displayError;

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
                    if (widget.verificationBuilder != null)
                      widget.verificationBuilder!(context, _onTokenChanged)
                    else
                      CrashVerificationWidget(onTokenChanged: _onTokenChanged),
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
