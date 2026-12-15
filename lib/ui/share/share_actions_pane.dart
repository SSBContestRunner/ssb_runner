import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_formatters.dart';
import 'package:ssb_runner/ui/share/share_session_types.dart';

/// The five sharing methods: WeChat QR, PNG clipboard/file and the text links.
class ShareActionsPane extends StatelessWidget {
  const new({super.key, required this.props});

  final ShareActionsProps props;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final saveUrl = props.payload.saveUrl(baseUrl: props.shareBaseUrl);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildScanCard(context, l10n, scheme, saveUrl),
        const SizedBox(height: 12),
        _buildDesktopCard(l10n),
        const SizedBox(height: 12),
        _buildTextCard(context, l10n, scheme),
      ],
    );
  }

  Widget _buildScanCard(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    String saveUrl,
  ) => _ActionCard(
    title: l10n.shareScanTitle,
    child: Row(
      children: [
        SizedBox(
          width: 200,
          height: 200,
          child: CustomPaint(
            key: const Key('shareWeChatQrCode'),
            painter: _DialogQrPainter(data: saveUrl),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            l10n.shareScanSteps,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
          ),
        ),
      ],
    ),
  );

  Widget _buildDesktopCard(AppLocalizations l10n) => _ActionCard(
    title: l10n.shareDesktopTitle,
    child: Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          key: const Key('shareCopyImageButton'),
          onPressed: props.exporting ? null : props.onCopyImage,
          icon: const Icon(Icons.copy_all_outlined, size: 18),
          label: Text(l10n.shareCopyImage),
        ),
        OutlinedButton.icon(
          key: const Key('shareSavePngButton'),
          onPressed: props.exporting ? null : props.onSavePng,
          icon: const Icon(Icons.download_outlined, size: 18),
          label: Text(l10n.shareSavePng),
        ),
      ],
    ),
  );

  Widget _buildTextCard(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) => _ActionCard(
    title: l10n.shareTextSectionTitle,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: SelectableText(
            props.report,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.4),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('shareCopyTextButton'),
              onPressed: props.onCopyReport,
              icon: const Icon(Icons.article_outlined, size: 18),
              label: Text(l10n.shareCopyText),
            ),
            OutlinedButton.icon(
              key: const Key('shareCopyLinkButton'),
              onPressed: props.onCopyLink,
              icon: const Icon(Icons.link, size: 18),
              label: Text(l10n.shareCopyLink),
            ),
            OutlinedButton.icon(
              key: const Key('shareCopyTokenButton'),
              onPressed: props.onCopyToken,
              icon: const Icon(Icons.emoji_events_outlined, size: 18),
              label: Text(l10n.shareCopyToken),
            ),
          ],
        ),
      ],
    ),
  );
}

class _ActionCard extends StatelessWidget {
  const new({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _DialogQrPainter extends CustomPainter {
  const new({required this.data});

  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    paintQrCode(canvas, data: data, rect: Offset.zero & size, cornerRadius: 8);
  }

  @override
  bool shouldRepaint(covariant _DialogQrPainter old) => old.data != data;
}
