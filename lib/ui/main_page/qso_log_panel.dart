import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_list.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_metrics.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_dialog.dart';

class QsoLogPanel extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final qsos = ref.watch(qsoRecordListProvider);
    final correctionRows = ref.watch(qsoCorrectionsProvider);
    final corrections = correctionRows.length;
    final marked = qsos.where((qso) => qso.isMarked).length;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ConstrainedBox(
            // Grows with the text scale instead of clipping the subtitle.
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Expanded(child: _LogTitle(context, l10n)),
                  _LogChip(
                    chip: (
                      label: l10n.logCount(qsos.length),
                      background: scheme.secondaryContainer,
                      foreground: scheme.onSecondaryContainer,
                    ),
                  ),
                  if (corrections > 0) ...[
                    const SizedBox(width: 6),
                    _LogChip(
                      chip: (
                        label: l10n.logCorrections(corrections),
                        background: scheme.errorContainer,
                        foreground: scheme.onErrorContainer,
                      ),
                      icon: Icons.error_outline,
                      onTap: () =>
                          showQsoVoiceReplayDialog(context, correctionRows),
                    ),
                  ],
                  const SizedBox(width: 6),
                  _LogChip(
                    chip: (
                      label: l10n.logMarkedChip(marked),
                      background: scheme.tertiaryContainer,
                      foreground: scheme.onTertiaryContainer,
                    ),
                    icon: Icons.star_rounded,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: scheme.outlineVariant),
          const _LogHeader(),
          const Expanded(child: QsoRecordList()),
        ],
      ),
    );
  }
}

class _LogTitle extends StatelessWidget {
  const new(this.context, this.l10n);

  final BuildContext context;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext _) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        l10n.qsoRecordsTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 1),
      Text(
        l10n.logSubtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

class _LogChip extends StatelessWidget {
  const new({required this.chip, this.icon, this.onTap});

  /// Label plus the two colours the chip is painted with.
  final ({String label, Color background, Color foreground}) chip;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: chip.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: chip.foreground),
            const SizedBox(width: 4),
          ],
          Text(
            chip.label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: chip.foreground),
          ),
        ],
      ),
    );

    if (onTap == null) {
      return content;
    }
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Semantics(button: true, child: content),
    );
  }
}

class _LogHeader extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.5);

    return Container(
      height: 34,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showReplay = constraints.maxWidth >= qsoReplayColumnMinWidth;
          return Row(
            children: [
              SizedBox(
                width: qsoUtcColumnWidth,
                child: _headerCell(l10n.tableUtc, style),
              ),
              Expanded(
                flex: qsoCallColumnFlex.toInt(),
                child: _headerCell(l10n.tableCall, style),
              ),
              SizedBox(
                width: qsoRstColumnWidth,
                child: _headerCell(l10n.tableRst, style),
              ),
              Expanded(
                flex: qsoExchangeColumnFlex.toInt(),
                child: _headerCell(l10n.tableExchange, style),
              ),
              SizedBox(
                width: qsoCorrectionsColumnWidth,
                child: _headerCell(l10n.tableCorrections, style),
              ),
              if (constraints.maxWidth >= qsoMarkColumnMinWidth)
                SizedBox(
                  width: qsoMarkColumnWidth,
                  child: _headerCell('', style),
                ),
              if (showReplay) const SizedBox(width: qsoReplayColumnWidth),
            ],
          );
        },
      ),
    );
  }

  Widget _headerCell(String label, TextStyle? style) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: qsoCellPadding),
      child: Text(
        label,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
