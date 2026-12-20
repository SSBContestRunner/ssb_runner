import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show FutureProviderFamily, StreamProviderFamily;
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';

final FutureProviderFamily<PracticeRunEntry?, String> practiceRunEntryProvider =
    FutureProvider.autoDispose.family<PracticeRunEntry?, String>((ref, runId) {
      ref.watch(listeningReviewRevisionProvider);
      return ref.watch(practiceRunDetailStoreProvider).findEntry(runId);
    });

/// Raw rows of one historical run; the stream is disposed with the page.
final StreamProviderFamily<List<QsoTableData>, String>
practiceRunRecordsProvider = StreamProvider.autoDispose
    .family<List<QsoTableData>, String>((ref, runId) {
      return ref.watch(appDatabaseProvider).watchQsosForRun(runId);
    });

@immutable
class PracticeRunNeighborsQuery {
  const new({required this.runId, required this.filter});

  final String runId;
  final PracticeRunFilter filter;

  @override
  bool operator ==(Object other) =>
      other is PracticeRunNeighborsQuery &&
      other.runId == runId &&
      other.filter == filter;

  @override
  int get hashCode => Object.hash(runId, filter);
}

/// Adjacent runs for the detail page navigation.
final FutureProviderFamily<
  ({String? earlier, String? newer}),
  PracticeRunNeighborsQuery
>
practiceRunNeighborsProvider = FutureProvider.autoDispose
    .family<({String? earlier, String? newer}), PracticeRunNeighborsQuery>((
      ref,
      query,
    ) {
      ref.watch(listeningReviewRevisionProvider);
      return ref
          .watch(practiceRunDetailStoreProvider)
          .neighbors(query.runId, query.filter);
    });

final FutureProvider<PracticeRunSummary?> recentReviewableProvider =
    FutureProvider.autoDispose<PracticeRunSummary?>((ref) {
      ref.watch(listeningReviewRevisionProvider);
      return ref.watch(practiceRunDetailStoreProvider).recentReviewable();
    });

final FutureProvider<List<PracticeRunEntry>> practiceRunHistoryEntriesProvider =
    FutureProvider.autoDispose<List<PracticeRunEntry>>((ref) {
      ref.watch(listeningReviewRevisionProvider);
      return ref.watch(practiceRunDetailStoreProvider).recentEntries();
    });
