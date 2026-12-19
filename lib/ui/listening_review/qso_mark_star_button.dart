import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';

/// Reusable star button with optimistic, serialised mark persistence.
class QsoMarkStarButton extends StatelessWidget {
  const new({super.key, required this.target, required this.appearance});

  final QsoMarkKey target;
  final ({
    bool marked,
    double size,
    double hitSize,
    String? semanticLabelSuffix,
  })
  appearance;

  @override
  Widget build(BuildContext context) {
    final container = context
        .findAncestorWidgetOfExactType<UncontrolledProviderScope>()
        ?.container;
    if (container == null) {
      return _StarView(
        marked: appearance.marked,
        style: (
          size: appearance.size,
          hitSize: appearance.hitSize,
          label: appearance.semanticLabelSuffix ?? '',
          tooltip: null,
        ),
        onTap: null,
      );
    }
    return Consumer(
      builder: (context, ref, _) {
        final l10n = Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        );
        final overlay = ref.watch(qsoMarkOverlayProvider);
        final marked = overlay[target] ?? appearance.marked;
        final tooltip = marked
            ? (l10n?.unmarkRecord ?? 'Remove mark')
            : (l10n?.markRecord ?? 'Mark');
        final suffix = appearance.semanticLabelSuffix;
        return _StarView(
          marked: marked,
          style: (
            size: appearance.size,
            hitSize: appearance.hitSize,
            label: suffix == null ? tooltip : '$tooltip $suffix',
            tooltip: tooltip,
          ),
          onTap: () => ref
              .read(qsoMarkOverlayProvider.notifier)
              .toggle(key: target, confirmed: appearance.marked),
        );
      },
    );
  }
}

class _StarView extends StatelessWidget {
  const new({required this.marked, required this.style, required this.onTap});

  final bool marked;
  final ({double size, double hitSize, String label, String? tooltip}) style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Semantics(
      button: true,
      toggled: marked,
      label: style.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: style.hitSize,
          height: style.hitSize,
          child: Center(
            child: Icon(
              marked ? Icons.star_rounded : Icons.star_border_rounded,
              size: style.size,
              color: marked ? scheme.tertiary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
    final tip = style.tooltip;
    return tip == null ? content : Tooltip(message: tip, child: content);
  }
}
