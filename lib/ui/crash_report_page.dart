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
    actions: CrashReportActions(
      onSendReport: request.onSendReport,
      onClose: request.onClose,
    ),
    options: CrashReportPageOptions(canSendReport: request.canSendReport),
  );
}

/// Builder override for rendering the verification challenge in tests.
typedef CrashVerificationBuilder = Widget Function(
  BuildContext context,
  ValueChanged<String?> onTokenChanged,
);

/// What the two closing buttons of [CrashReportPage] do.
class CrashReportActions {
  const new({required this.onSendReport, required this.onClose});

  /// Publishes the report as a GitHub issue.
  final VoidCallback onSendReport;

  /// Dismisses the page without publishing.
  final VoidCallback onClose;
}

/// Deployment switches and test overrides of [CrashReportPage].
class CrashReportPageOptions {
  const new({
    required this.canSendReport,
    this.verificationRequired,
    this.verificationBuilder,
  });

  /// Whether this build may publish the report at all.
  final bool canSendReport;

  /// Overrides [crashVerificationRequired] in tests.
  final bool? verificationRequired;

  /// Overrides [CrashVerificationWidget] in tests.
  final CrashVerificationBuilder? verificationBuilder;
}

/// Full-screen error page shown when an unhandled error reaches Catcher2.
class CrashReportPage extends StatefulWidget {
  const new({
    required this.report,
    required this.actions,
    required this.options,
    super.key,
  });

  final CrashReportModel report;
  final CrashReportActions actions;
  final CrashReportPageOptions options;

  @override
  State<CrashReportPage> createState() => _CrashReportPageState();
}

class _CrashReportPageState extends State<CrashReportPage> {
  String? _verificationToken;
  bool _submitted = false;

  CrashReportPageOptions get _options => widget.options;

  bool get _requiresVerification =>
      _options.canSendReport &&
      (_options.verificationRequired ?? crashVerificationRequired);

  bool get _canSubmit {
    if (!_options.canSendReport) {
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
    final l10n = AppLocalizations.of(context);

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
                  const _CrashHeader(),
                  const SizedBox(height: 24),
                  _CrashErrorCard(
                    message:
                        widget.report.displayError?.toString() ??
                        l10n.unknownError,
                  ),
                  if (_requiresVerification) ...[
                    const SizedBox(height: 20),
                    _buildVerification(context),
                  ],
                  const SizedBox(height: 24),
                  _CrashActionBar(
                    canSendReport: _options.canSendReport,
                    onSend: _canSubmit ? () => _sendReport(context) : null,
                    onClose: () => _close(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVerification(BuildContext context) {
    final builder = _options.verificationBuilder;
    if (builder != null) {
      return builder(context, _onTokenChanged);
    }
    return CrashVerificationWidget(onTokenChanged: _onTokenChanged);
  }

  void _sendReport(BuildContext context) {
    if (!_canSubmit) {
      return;
    }
    _submitted = true;
    setPendingCrashVerificationToken(_verificationToken);
    _verificationToken = null;
    widget.actions.onSendReport();
    Navigator.of(context, rootNavigator: true).pop();
  }

  void _close(BuildContext context) {
    _verificationToken = null;
    clearPendingCrashVerificationToken();
    widget.actions.onClose();
    Navigator.of(context, rootNavigator: true).pop();
  }
}

/// Title block of [CrashReportPage].
class _CrashHeader extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);

    return Column(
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
      ],
    );
  }
}

/// Monospace card with the readable form of the caught error.
class _CrashErrorCard extends StatelessWidget {
  const new({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SelectableText(message, style: theme.textTheme.bodySmall),
    );
  }
}

/// Send, export, copy and close buttons of [CrashReportPage].
class _CrashActionBar extends StatelessWidget {
  const new({
    required this.canSendReport,
    required this.onSend,
    required this.onClose,
  });

  final bool canSendReport;
  final VoidCallback? onSend;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      children: [
        if (canSendReport)
          FilledButton.icon(
            onPressed: onSend,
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
        TextButton(onPressed: onClose, child: Text(l10n.close)),
      ],
    );
  }
}
