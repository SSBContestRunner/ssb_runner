import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_input.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview_rows.dart';

export 'package:ssb_runner/training/share_protocol/share_protocol_models.dart'
    show ShareProtocolResult;

/// In-memory inbox for a newly received read-only share preview.
///
/// The token is never persisted and receiving a preview never arms a challenge.
final shareProtocolPreviewProvider =
    NotifierProvider<_ShareProtocolPreviewInbox, ShareProtocolResult?>(
      _ShareProtocolPreviewInbox.new,
    );

/// Reads a `#share=` token captured by the browser shell.
ShareProtocolResult readWebSharePreview(String raw) {
  return ShareProtocolReader.readToken(
    raw,
    markerVersion: 'new',
    inputKind: 'url',
  );
}

/// Reads a legacy `?challenge=` value intercepted on the web build.
ShareProtocolResult readWebChallengePreview(String raw) {
  return ShareProtocolInputReader.readText(raw);
}

/// Reads a token forwarded by another browser tab.
ShareProtocolResult readForwardedSharePreview(String rawPayload) {
  final trimmed = rawPayload.trim();
  final legacy = RegExp(r'^v([12]):(.+)$').firstMatch(trimmed);
  if (legacy != null) {
    return ShareProtocolReader.readToken(
      legacy.group(2)!,
      markerVersion: 'v${legacy.group(1)}',
      inputKind: 'legacy',
    );
  }
  return ShareProtocolInputReader.readText(rawPayload);
}

/// Reads a text pasted into the challenge dialog.
ShareProtocolResult readPastedSharePreview(String text) {
  return ShareProtocolInputReader.readPaste(text);
}

class _ShareProtocolPreviewInbox extends Notifier<ShareProtocolResult?> {
  @override
  ShareProtocolResult? build() => null;

  ShareProtocolResult? get preview => state;

  set preview(ShareProtocolResult result) => state = result;

  void clear(ShareProtocolResult result) {
    if (identical(state, result)) state = null;
  }
}

/// Read-only presentation of a new-protocol or legacy share message.
class ShareProtocolReadonlyPreview extends StatelessWidget {
  const new({super.key, required this.result});

  final ShareProtocolResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final rows = SharePreviewRows.build(l10n, result);
    final operationRows = SharePreviewRows.operations(l10n, result);
    return Container(
      key: const Key('shareProtocolReadonlyPreview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.sharePreviewReadonlyTitle,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          _LegacyNotice(format: result.format),
          const SizedBox(height: 6),
          for (final row in rows) _PreviewLine(text: '${row.$1}: ${row.$2}'),
          _OperationSection(l10n: l10n, rows: operationRows),
          _DiagnosticSection(l10n: l10n, diagnostics: result.diagnostics),
        ],
      ),
    );
  }
}

class _PreviewLine extends StatelessWidget {
  const new({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _LegacyNotice extends StatelessWidget {
  const new({required this.format});

  final String format;

  @override
  Widget build(BuildContext context) {
    if (format != 'legacy') return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        AppLocalizations.of(context).sharePreviewLegacyNotice,
        key: const Key('sharePreviewLegacyNotice'),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: scheme.tertiary),
      ),
    );
  }
}

class _OperationSection extends StatelessWidget {
  const new({required this.l10n, required this.rows});

  final AppLocalizations l10n;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Text(
          l10n.sharePreviewOperations,
          style: Theme.of(context).textTheme.labelMedium,
        ),
        for (final row in rows) _PreviewLine(text: '${row.$1}: ${row.$2}'),
      ],
    );
  }
}

class _DiagnosticSection extends StatelessWidget {
  const new({required this.l10n, required this.diagnostics});

  final AppLocalizations l10n;
  final List<ShareProtocolDiagnostic> diagnostics;

  @override
  Widget build(BuildContext context) {
    if (diagnostics.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Text(
          l10n.sharePreviewDiagnostics,
          style: Theme.of(context).textTheme.labelMedium,
        ),
        for (var i = 0; i < diagnostics.length; i++)
          Text(
            '${diagnostics[i].path}: ${diagnostics[i].reason}'
            ' (${diagnostics[i].affectedOperations.join(', ')})',
            key: Key('shareProtocolDiagnostic-$i'),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.error),
          ),
      ],
    );
  }
}

/// Dialog used when a message arrives from boot or another browser tab.
class ShareProtocolPreviewDialog extends StatelessWidget {
  const new({super.key, required this.result});

  final ShareProtocolResult result;

  Future<void> _copyOriginal(BuildContext context) async {
    final token = result.token;
    if (token == null) return;
    await Clipboard.setData(ClipboardData(text: token));
    if (!context.mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(l10n.sharePreviewCopied)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      key: const Key('shareProtocolPreviewDialog'),
      title: Text(l10n.sharePreviewDialogTitle),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: ShareProtocolReadonlyPreview(result: result),
        ),
      ),
      actions: [
        if (result.token != null)
          TextButton(
            key: const Key('shareProtocolCopyOriginal'),
            onPressed: () => _copyOriginal(context),
            child: Text(l10n.sharePreviewCopyOriginal),
          ),
        TextButton(
          key: const Key('shareProtocolClose'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.sharePreviewClose),
        ),
      ],
    );
  }
}
