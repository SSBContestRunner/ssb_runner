import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';
import 'package:ssb_runner/ui/share/share_session_types.dart';

/// Poster preview plus the theme, language and privacy controls.
class SharePreviewPane extends StatelessWidget {
  const new({super.key, required this.props});

  final SharePreviewProps props;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPosterPreview(l10n, scheme),
        const SizedBox(height: 12),
        _buildThemeSelector(l10n),
        const SizedBox(height: 8),
        _buildLanguageRow(context, l10n, scheme),
        const SizedBox(height: 4),
        ..._buildToggleSwitches(context, l10n),
      ],
    );
  }

  Widget _buildPosterPreview(AppLocalizations l10n, ColorScheme scheme) =>
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Semantics(
            label: l10n.sharePreviewSemantics,
            image: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: CustomPaint(painter: props.painter),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _buildThemeSelector(AppLocalizations l10n) =>
      SegmentedButton<SharePosterTheme>(
        key: const Key('shareThemeSegmented'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: SharePosterTheme.light,
            icon: const Icon(Icons.light_mode_outlined, size: 16),
            label: Text(l10n.shareThemeLight),
          ),
          ButtonSegment(
            value: SharePosterTheme.dark,
            icon: const Icon(Icons.dark_mode_outlined, size: 16),
            label: Text(l10n.shareThemeDark),
          ),
        ],
        selected: {props.theme},
        onSelectionChanged: (selection) =>
            props.onThemeChanged(selection.first),
      );

  Widget _buildLanguageRow(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) => Row(
    children: [
      Text(
        l10n.shareLanguageLabel,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: scheme.onSurfaceVariant),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: DropdownButtonFormField<SharePosterLanguage>(
          key: const Key('shareLanguageDropdown'),
          initialValue: props.language,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          items: [
            for (final item in SharePosterLanguage.values)
              DropdownMenuItem(value: item, child: Text(item.shortLabel)),
          ],
          onChanged: (value) {
            if (value != null) props.onLanguageChanged(value);
          },
        ),
      ),
    ],
  );

  List<Widget> _buildToggleSwitches(
    BuildContext context,
    AppLocalizations l10n,
  ) => [
    SwitchListTile(
      key: const Key('shareHideCallsignSwitch'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: props.hideCallsign,
      title: Text(
        l10n.shareHideCallsign,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      onChanged: props.onHideCallsignChanged,
    ),
    if (props.hasChallenge)
      SwitchListTile(
        key: const Key('shareShowChallengeSwitch'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: props.showChallenge,
        title: Text(
          l10n.shareShowChallenge,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        onChanged: props.onShowChallengeChanged,
      ),
  ];
}
