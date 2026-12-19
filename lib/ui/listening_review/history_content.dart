import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/ui/listening_review/history_table.dart';

class HistoryPageHeader extends StatelessWidget {
  const new({
    super.key,
    required this.labels,
    required this.onBack,
    required this.trailing,
  });

  final ({String title, String backLabel}) labels;
  final VoidCallback onBack;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          OutlinedButton.icon(
            onPressed: onBack,
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
            label: Text(labels.backLabel),
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.primary,
              side: BorderSide(color: scheme.outlineVariant),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              labels.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

class HistoryListTitleBar extends StatelessWidget {
  const new({super.key, required this.total});

  final int? total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
      child: Row(
        children: [
          Text(
            l10n.backToPracticeHistory,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          if (total != null)
            Text(
              l10n.practiceRunCountAll(total!),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          const Spacer(),
          Text(
            l10n.practiceRunOrderDesc,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class HistoryMigrationProgress extends StatelessWidget {
  const new({super.key, required this.state});

  final ListeningReviewMigrationState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
      child: Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              value: state.total > 0 ? state.fraction : null,
              minHeight: 4,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            l10n.historyMigrationProgress(state.processed, state.total),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class HistoryCatalogBody extends StatelessWidget {
  const new({
    super.key,
    required this.catalog,
    required this.controller,
    required this.actions,
  });

  final AsyncValue<ListeningReviewCatalogState> catalog;
  final ScrollController controller;
  final ({ValueChanged<PracticeRunSummary> open, VoidCallback retry}) actions;

  @override
  Widget build(BuildContext context) {
    return catalog.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => _HistoryMessage(
        icon: Icons.error_outline_rounded,
        title: AppLocalizations.of(context).historyLoadFailed,
        body: '$error',
        action: TextButton(
          onPressed: actions.retry,
          child: Text(AppLocalizations.of(context).retry),
        ),
      ),
      data: (state) => _data(context, state),
    );
  }

  Widget _data(BuildContext context, ListeningReviewCatalogState state) {
    final l10n = AppLocalizations.of(context);
    if (state.totalCount == 0) {
      return _HistoryMessage(
        icon: Icons.headphones_outlined,
        title: l10n.historyEmptyTitle,
        body: l10n.historyEmptyBody,
      );
    }
    if (state.matchingCount == 0) {
      return _HistoryMessage(
        icon: Icons.filter_alt_off_outlined,
        title: l10n.historyNoMatchTitle,
        body: l10n.historyNoMatchBody,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 640;
        return Column(
          children: [
            if (!narrow) const HistoryTableHeader(),
            Expanded(
              child: ListView.builder(
                key: const PageStorageKey('listeningReviewHistoryList'),
                controller: controller,
                itemCount: state.items.length,
                itemBuilder: (context, index) {
                  final row = state.items[index];
                  return narrow
                      ? HistoryMobileCard(
                          summary: row,
                          onTap: () => actions.open(row),
                        )
                      : HistoryTableRow(
                          summary: row,
                          onTap: () => actions.open(row),
                        );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class HistoryMatchingFooter extends StatelessWidget {
  const new({super.key, required this.matching, required this.loadingMore});

  final int? matching;
  final bool loadingMore;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Text(
            matching == null ? '' : l10n.practiceRunCountMatching(matching!),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const Spacer(),
          if (loadingMore)
            Text(
              l10n.historyLoadingMore,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

class _HistoryMessage extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}
