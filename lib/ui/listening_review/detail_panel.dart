import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/ui/listening_review/blind_review_page.dart';
import 'package:ssb_runner/ui/listening_review/detail_panel_deps.dart';

/// Loads one catalogue entry and renders its details and filters.
class DetailPanel extends ConsumerStatefulWidget {
  const new({super.key, required this.runId, required this.filter});

  final String runId;
  final PracticeRunFilter filter;

  @override
  ConsumerState<DetailPanel> createState() => _DetailPanelState();
}

class _DetailPanelState extends ConsumerState<DetailPanel> {
  DetailRowFilter _rowFilter = DetailRowFilter.all;

  @override
  void didUpdateWidget(covariant DetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runId != widget.runId) {
      _rowFilter = DetailRowFilter.all;
    }
  }

  void _selectContent(ReplayContent content) {
    ref.read(qsoVoiceReplayProvider.notifier).stop();
    ref.read(reviewReplayContentProvider.notifier).select(content);
  }

  Future<void> _openBlind(DetailReviewView view) async {
    ref.read(qsoVoiceReplayProvider.notifier).stop();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BlindReviewPage(
          runId: widget.runId,
          rows: view.blindQueue,
          contestId: view.contestId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entryAsync = ref.watch(practiceRunEntryProvider(widget.runId));
    final rowsAsync = ref.watch(practiceRunRecordsProvider(widget.runId));
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: entryAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => _DetailMessage(
          title: AppLocalizations.of(context).detailLoadFailed,
          body: '$error',
          onRetry: () => ref.invalidate(practiceRunEntryProvider(widget.runId)),
        ),
        data: (entry) {
          if (entry == null) {
            return _DetailMessage(
              title: AppLocalizations.of(context).detailLoadFailed,
              body: AppLocalizations.of(context).historyNoMatchBody,
            );
          }
          return _buildEntry(context, entry, rowsAsync);
        },
      ),
    );
  }

  Widget _buildEntry(
    BuildContext context,
    PracticeRunEntry entry,
    AsyncValue<List<QsoTableData>> rowsAsync,
  ) {
    final l10n = AppLocalizations.of(context);
    final rows = rowsAsync.value;
    if (rowsAsync.isLoading && rows == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (rowsAsync.hasError && rows == null) {
      return _DetailMessage(
        title: l10n.detailLoadFailed,
        body: '${rowsAsync.error}',
        onRetry: () => ref.invalidate(practiceRunRecordsProvider(widget.runId)),
      );
    }
    final content = ref.watch(reviewReplayContentProvider);
    final view = buildDetailReviewView(
      entry: entry,
      rawRows: rows ?? const <QsoTableData>[],
      filter: _rowFilter,
      isMarked: (row) => effectiveMarked(ref, row),
    );
    return Column(
      children: [
        DetailRunInfo(entry: entry, counts: view.counts),
        if (view.counts.hasDetails) _buildControls(l10n, view, content),
        Expanded(
          child: view.counts.hasDetails
              ? _buildRows(context, view, content)
              : _DetailMessage(
                  icon: Icons.notes_rounded,
                  title: l10n.detailNoDetailsTitle,
                  body: l10n.detailNoDetailsBody,
                ),
        ),
        const ReplayPlayerBar(),
      ],
    );
  }

  Widget _buildControls(
    AppLocalizations l10n,
    DetailReviewView view,
    ReplayContent content,
  ) {
    final blindState = BlindActionState(
      enabled: view.blindQueue.isNotEmpty,
      reason: view.blindQueue.isEmpty
          ? l10n.blindNoReplayable
          : l10n.blindReviewTitle,
    );
    return DetailControlsBar(
      state: DetailControlsState(
        filter: _rowFilter,
        counts: view.filterCounts,
        content: content,
        blind: blindState,
      ),
      actions: DetailControlsActions(
        onFilterChanged: (value) => setState(() => _rowFilter = value),
        onContentChanged: _selectContent,
        onBlind: () => _openBlind(view),
      ),
    );
  }

  Widget _buildRows(
    BuildContext context,
    DetailReviewView view,
    ReplayContent content,
  ) {
    if (view.filteredRows.isEmpty) {
      final l10n = AppLocalizations.of(context);
      return _DetailMessage(
        icon: Icons.filter_alt_off_outlined,
        title: l10n.historyNoMatchTitle,
        body: l10n.historyNoMatchBody,
      );
    }
    return DetailQsoTable(
      rows: view.filteredRows,
      playback: (content: content, contestId: view.contestId),
      onPlay: (row) => playReviewRecord(context, ref, (
        runId: widget.runId,
        row: row,
        content: content,
        contestId: view.contestId,
        blind: false,
        forceRestart: false,
      )),
    );
  }
}

class _DetailMessage extends StatelessWidget {
  const new({
    required this.title,
    required this.body,
    this.icon = Icons.info_outline_rounded,
    this.onRetry,
  });

  final String title;
  final String body;
  final IconData icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 38, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              TextButton(onPressed: onRetry, child: Text(l10n.retry)),
            ],
          ],
        ),
      ),
    );
  }
}
