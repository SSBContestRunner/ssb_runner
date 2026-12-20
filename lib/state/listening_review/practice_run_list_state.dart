import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';

class ListeningReviewCatalogState {
  const new({
    required this.items,
    required this.counts,
    required this.pageInfo,
  });

  final List<PracticeRunSummary> items;
  final ({int total, int matching}) counts;
  final ({bool hasMore, bool loadingMore, PracticeRunCursor? cursor}) pageInfo;

  int get totalCount => counts.total;
  int get matchingCount => counts.matching;
  bool get hasMore => pageInfo.hasMore;
  bool get loadingMore => pageInfo.loadingMore;
  PracticeRunCursor? get cursor => pageInfo.cursor;

  ListeningReviewCatalogState copyWith({
    List<PracticeRunSummary>? items,
    ({int total, int matching})? counts,
    ({bool hasMore, bool loadingMore, PracticeRunCursor? cursor})? pageInfo,
  }) => ListeningReviewCatalogState(
    items: items ?? this.items,
    counts: counts ?? this.counts,
    pageInfo: pageInfo ?? this.pageInfo,
  );
}
