import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/input/input_isolation.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_meta_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/ui/listening_review/history_content.dart';
import 'package:ssb_runner/ui/listening_review/history_filter_bar.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_detail_route.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_failure_toaster.dart';

class ListeningReviewHistoryPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ListeningReviewHistoryPage> createState() =>
      _ListeningReviewHistoryPageState();
}

class _ListeningReviewHistoryPageState
    extends ConsumerState<ListeningReviewHistoryPage> {
  final ScrollController _scrollController = ScrollController();
  PracticeRunFilter _filter = PracticeRunFilter.all;

  @override
  void initState() {
    super.initState();
    enterReviewInputIsolation();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 300) {
      unawaited(
        ref.read(listeningReviewCatalogProvider(_filter).notifier).loadMore(),
      );
    }
  }

  void _onFilterChanged(PracticeRunFilter filter) {
    if (filter == _filter) return;
    setState(() => _filter = filter);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  Future<void> _openDetail(PracticeRunSummary summary) async {
    final offset = _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;
    await openListeningReviewDetail(
      context,
      runId: summary.runId,
      filter: _filter,
    );
    if (!mounted) return;
    await ref.read(listeningReviewCatalogProvider(_filter).notifier).reload();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreOffset(offset));
  }

  void _restoreOffset(double offset) {
    if (!mounted || !_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(math.min(offset, max));
  }

  Future<void> _reviewRecent() async {
    final summary = await ref.read(recentReviewableSummaryProvider.future);
    if (!mounted || summary == null) return;
    await _openDetail(summary);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final catalog = ref.watch(listeningReviewCatalogProvider(_filter));
    final months = ref.watch(practiceRunMonthsProvider).value ?? const [];
    final recent = ref.watch(recentReviewableSummaryProvider).value;
    final migration = ref.watch(listeningReviewMigrationProvider);
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            HistoryPageHeader(
              labels: (
                title: l10n.listeningReviewTitle,
                backLabel: l10n.backToMain,
              ),
              onBack: () => Navigator.of(context).pop(),
              trailing: FilledButton(
                key: const Key('reviewRecentRunButton'),
                onPressed: recent == null ? null : _reviewRecent,
                child: Text(l10n.reviewRecentRun),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Container(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.6),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      HistoryListTitleBar(total: catalog.value?.totalCount),
                      HistoryFilterBar(
                        filter: _filter,
                        months: months,
                        onChanged: _onFilterChanged,
                      ),
                      if (migration.isRunning)
                        HistoryMigrationProgress(state: migration),
                      Expanded(
                        child: HistoryCatalogBody(
                          catalog: catalog,
                          controller: _scrollController,
                          actions: (
                            open: _openDetail,
                            retry: () => ref
                                .read(
                                  listeningReviewCatalogProvider(_filter)
                                      .notifier,
                                )
                                .reload(),
                          ),
                        ),
                      ),
                      HistoryMatchingFooter(
                        matching: catalog.value?.matchingCount,
                        loadingMore: catalog.value?.loadingMore ?? false,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const QsoMarkFailureToaster(),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    leaveReviewInputIsolation();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }
}
