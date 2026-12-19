import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';

class DetailNavigation {
  const new({
    required this.earlier,
    required this.newer,
    required this.onEarlier,
    required this.onNewer,
  });

  final String? earlier;
  final String? newer;
  final VoidCallback? onEarlier;
  final VoidCallback? onNewer;
}

class DetailTopBar extends StatelessWidget {
  const new({
    super.key,
    required this.timeLabel,
    required this.navigation,
    required this.onBack,
  });

  final String timeLabel;
  final DetailNavigation navigation;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final back = _backButton(context, l10n, scheme);
    final title = _title(context, l10n);
    final neighbours = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          timeLabel,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(width: 12),
        KeyedSubtree(
          key: const Key('previousRunButton'),
          child: _NeighborButton(
            label: l10n.previousRun,
            icon: Icons.chevron_left_rounded,
            onPressed: navigation.onEarlier,
          ),
        ),
        const SizedBox(width: 8),
        KeyedSubtree(
          key: const Key('nextRunButton'),
          child: _NeighborButton(
            label: l10n.nextRun,
            iconAfter: true,
            icon: Icons.chevron_right_rounded,
            onPressed: navigation.onNewer,
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 720) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    back,
                    const SizedBox(width: 16),
                    Expanded(child: title),
                  ],
                ),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: neighbours),
              ],
            );
          }
          return Row(
            children: [
              back,
              const SizedBox(width: 16),
              Expanded(child: title),
              neighbours,
            ],
          );
        },
      ),
    );
  }

  Widget _backButton(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) => OutlinedButton.icon(
    key: const Key('detailBackButton'),
    onPressed: onBack,
    icon: const Icon(Icons.chevron_left_rounded, size: 18),
    label: Text(l10n.backToPracticeHistory),
    style: OutlinedButton.styleFrom(
      foregroundColor: scheme.primary,
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );

  Widget _title(BuildContext context, AppLocalizations l10n) => Text(
    l10n.listeningReviewTitle,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontWeight: FontWeight.w700),
  );
}

class _NeighborButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.iconAfter = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool iconAfter;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = OutlinedButton.styleFrom(
      foregroundColor: scheme.primary,
      disabledForegroundColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );
    final children = [
      if (!iconAfter) Icon(icon, size: 18),
      Text(label),
      if (iconAfter) Icon(icon, size: 18),
    ];
    return OutlinedButton(
      onPressed: onPressed,
      style: style,
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
