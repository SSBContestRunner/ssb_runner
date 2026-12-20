import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_format.dart';

/// Desktop table header of the practice-run history.
class HistoryTableHeader extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.3);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant),
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          Expanded(flex: 22, child: _cell(l10n.historyColumnTime, style)),
          Expanded(flex: 12, child: _cell(l10n.historyColumnContest, style)),
          Expanded(flex: 10, child: _cell(l10n.historyColumnMode, style)),
          Expanded(flex: 9, child: _cell(l10n.historyColumnDifficulty, style)),
          SizedBox(width: 66, child: _cell(l10n.historyColumnQso, style)),
          SizedBox(width: 68, child: _cell(l10n.historyColumnAccuracy, style)),
          SizedBox(width: 54, child: _cell(l10n.historyColumnErrors, style)),
          SizedBox(width: 70, child: _cell(l10n.historyColumnMarked, style)),
          const SizedBox(width: 24),
        ],
      ),
    );
  }

  Widget _cell(String text, TextStyle? style) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
}

class HistoryTableRow extends StatelessWidget {
  const new({super.key, required this.summary, required this.onTap});

  final PracticeRunSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final accuracy = '${(summary.counts.accuracy * 100).toStringAsFixed(1)}%';
    return InkWell(
      key: Key('historyRow_${summary.runId}'),
      onTap: onTap,
      child: Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 22,
              child: _text(
                formatPracticeRunTime(context, summary.schedule, l10n),
                context,
                strong: true,
              ),
            ),
            Expanded(
              flex: 12,
              child: _text(
                practiceRunContestName(l10n, summary.setup.contest),
                context,
              ),
            ),
            Expanded(
              flex: 10,
              child: _text(
                practiceRunModeName(l10n, summary.setup.modeId),
                context,
              ),
            ),
            Expanded(
              flex: 9,
              child: _text(
                practiceRunDifficultyName(l10n, summary.setup.difficultyId),
                context,
              ),
            ),
            SizedBox(
              width: 66,
              child: _text('${summary.counts.effectiveQsoCount}', context),
            ),
            SizedBox(width: 68, child: _text(accuracy, context)),
            SizedBox(
              width: 54,
              child: _errorText(context, l10n, summary.counts.errorRecordCount),
            ),
            SizedBox(width: 70, child: _marked(context, l10n, scheme)),
            SizedBox(
              width: 24,
              child: Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _text(String text, BuildContext context, {bool strong = false}) =>
      Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(fontWeight: strong ? FontWeight.w600 : FontWeight.w400),
      );

  Widget _errorText(BuildContext context, AppLocalizations l10n, int count) =>
      Text(
        '$count',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: count > 0
              ? Theme.of(context).colorScheme.error
              : Theme.of(context).colorScheme.onSurface,
        ),
      );

  Widget _marked(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final count = summary.counts.markedRecordCount;
    if (count == 0) {
      return Text(
        '0',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: scheme.onSurfaceVariant),
      );
    }
    return Row(
      children: [
        Icon(Icons.star_rounded, size: 16, color: scheme.tertiary),
        const SizedBox(width: 4),
        Text(
          '$count',
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: scheme.tertiary, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Narrow two-line card for the mobile history layout.
class HistoryMobileCard extends StatelessWidget {
  const new({super.key, required this.summary, required this.onTap});

  final PracticeRunSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final accuracy = '${(summary.counts.accuracy * 100).toStringAsFixed(1)}%';
    return InkWell(
      key: Key('historyRow_${summary.runId}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formatPracticeRunTime(context, summary.schedule, l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${practiceRunContestName(l10n, summary.setup.contest)} · '
                    '${practiceRunModeName(l10n, summary.setup.modeId)} · '
                    '${practiceRunDifficultyName(l10n, summary.setup.difficultyId)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _MobileCardStats(summary: summary, accuracy: accuracy),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileCardStats extends StatelessWidget {
  const new({required this.summary, required this.accuracy});

  final PracticeRunSummary summary;
  final String accuracy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final marked = summary.counts.markedRecordCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${summary.counts.effectiveQsoCount} QSO',
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(accuracy),
            if (marked > 0) ...[
              const SizedBox(width: 8),
              Icon(Icons.star_rounded, size: 15, color: scheme.tertiary),
              Text(' $marked', style: TextStyle(color: scheme.tertiary)),
            ],
          ],
        ),
      ],
    );
  }
}
