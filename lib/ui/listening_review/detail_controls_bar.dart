import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/detail_row_filter.dart';

class DetailFilterCounts {
  const new(this._counts);

  final Map<DetailRowFilter, int> _counts;

  int forFilter(DetailRowFilter filter) => _counts[filter] ?? 0;
}

class BlindActionState {
  const new({required this.enabled, required this.reason});

  final bool enabled;
  final String reason;
}

class DetailControlsState {
  const new({
    required this.filter,
    required this.counts,
    required this.content,
    required this.blind,
  });

  final DetailRowFilter filter;
  final DetailFilterCounts counts;
  final ReplayContent content;
  final BlindActionState blind;
}

class DetailControlsActions {
  const new({
    required this.onFilterChanged,
    required this.onContentChanged,
    required this.onBlind,
  });

  final ValueChanged<DetailRowFilter> onFilterChanged;
  final ValueChanged<ReplayContent> onContentChanged;
  final VoidCallback onBlind;
}

class DetailControlsBar extends StatelessWidget {
  const new({super.key, required this.state, required this.actions});

  final DetailControlsState state;
  final DetailControlsActions actions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final tabs = Wrap(
      spacing: 4,
      runSpacing: 6,
      children: [
        for (final item in DetailRowFilter.values)
          _FilterTab(
            label: _filterLabel(l10n, item),
            count: state.counts.forFilter(item),
            selected: item == state.filter,
            onTap: () => actions.onFilterChanged(item),
          ),
      ],
    );
    final actionWidgets = Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _ContentDropdown(
          content: state.content,
          onChanged: actions.onContentChanged,
        ),
        Tooltip(
          message: state.blind.enabled
              ? l10n.blindReviewTitle
              : state.blind.reason,
          child: FilledButton.icon(
            key: const Key('blindReviewButton'),
            onPressed: state.blind.enabled ? actions.onBlind : null,
            icon: const Icon(Icons.hearing_disabled_rounded, size: 18),
            label: Text(l10n.blindReviewTitle),
            style: FilledButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 640) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [tabs, const SizedBox(height: 8), actionWidgets],
            );
          }
          return Row(
            children: [
              Expanded(child: tabs),
              const SizedBox(width: 8),
              actionWidgets,
            ],
          );
        },
      ),
    );
  }

  String _filterLabel(AppLocalizations l10n, DetailRowFilter value) =>
      switch (value) {
        DetailRowFilter.all => l10n.detailFilterAll,
        DetailRowFilter.review => l10n.detailFilterReview,
        DetailRowFilter.marked => l10n.detailFilterMarked,
        DetailRowFilter.errors => l10n.detailFilterErrors,
        DetailRowFilter.correct => l10n.detailFilterCorrect,
      };
}

class _FilterTab extends StatelessWidget {
  const new({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              '$count',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: selected
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContentDropdown extends StatelessWidget {
  const new({required this.content, required this.onChanged});

  final ReplayContent content;
  final ValueChanged<ReplayContent> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.replayContentLabel,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(width: 6),
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<ReplayContent>(
              key: const Key('replayContentDropdown'),
              value: content,
              isDense: true,
              icon: const Icon(Icons.expand_more, size: 18),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurface),
              items: [
                for (final item in ReplayContent.values)
                  DropdownMenuItem<ReplayContent>(
                    value: item,
                    child: Text(_label(l10n, item)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) onChanged(value);
              },
            ),
          ),
        ),
      ],
    );
  }

  String _label(AppLocalizations l10n, ReplayContent value) => switch (value) {
    ReplayContent.both => l10n.replayContentBoth,
    ReplayContent.callOnly => l10n.replayContentCallOnly,
    ReplayContent.exchangeOnly => l10n.replayContentExchangeOnly,
  };
}
