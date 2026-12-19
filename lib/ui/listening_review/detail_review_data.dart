import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/training/listening_review/practice_run_counts.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/qso_replay_plan.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';
import 'package:ssb_runner/ui/listening_review/detail_controls_bar.dart';
import 'package:ssb_runner/ui/listening_review/detail_row_filter.dart';

export 'package:ssb_runner/training/listening_review/practice_run_models.dart'
    show PracticeRunEntry;

/// Filtered rows and counts of one catalogue entry.
class DetailReviewView {
  const new({
    required this.counts,
    required this.filterCounts,
    required this.rows,
    required this.contestId,
  });

  final PracticeRunCounts counts;
  final DetailFilterCounts filterCounts;
  final ({List<QsoResult> filtered, List<QsoResult> blind}) rows;
  final String? contestId;

  List<QsoResult> get filteredRows => rows.filtered;
  List<QsoResult> get blindQueue => rows.blind;
}

DetailReviewView buildDetailReviewView({
  required PracticeRunEntry entry,
  required List<QsoTableData> rawRows,
  required DetailRowFilter filter,
  required bool Function(QsoResult row) isMarked,
}) {
  final results = qsoResultsFromRecords(rawRows);
  final markedById = {for (final row in results) row.id: isMarked(row)};
  final counts = _countsFor(entry, rawRows, results, markedById);
  final filtered = [
    for (final row in results)
      if (detailRowMatches(row, filter, marked: markedById[row.id] ?? false))
        row,
  ];
  final contestId = entry.summary.setup.contest.contestId;
  final blindQueue = [
    for (final row in filtered)
      if (qsoReplayAvailability(row, contestId: contestId).callAvailable) row,
  ];
  return DetailReviewView(
    counts: counts,
    filterCounts: _filterCounts(results, markedById),
    rows: (filtered: filtered, blind: blindQueue),
    contestId: contestId,
  );
}

PracticeRunCounts _countsFor(
  PracticeRunEntry entry,
  List<QsoTableData> rawRows,
  List<QsoResult> results,
  Map<int, bool> markedById,
) {
  if (results.isEmpty) return entry.summary.counts;
  final review = decodeStoredReview(entry.reviewJson);
  final base = review == null
      ? practiceRunCountsFor(rawRows)
      : practiceRunCountsFor(
          rawRows,
          effectiveOverride: review.qsoCount,
          correctOverride: review.correctCount,
        );
  final marked = results.where((row) => markedById[row.id] ?? false).length;
  return PracticeRunCounts(
    score: base.score,
    records: QsoRecordCounts(
      total: results.length,
      errors: base.errorRecordCount,
      marked: marked,
    ),
  );
}

DetailFilterCounts _filterCounts(
  List<QsoResult> results,
  Map<int, bool> markedById,
) {
  var review = 0;
  var marked = 0;
  var errors = 0;
  var correct = 0;
  for (final row in results) {
    final isMarked = markedById[row.id] ?? false;
    if (row.hasError || isMarked) review++;
    if (isMarked) marked++;
    if (row.hasError) {
      errors++;
    } else {
      correct++;
    }
  }
  return DetailFilterCounts({
    DetailRowFilter.all: results.length,
    DetailRowFilter.review: review,
    DetailRowFilter.marked: marked,
    DetailRowFilter.errors: errors,
    DetailRowFilter.correct: correct,
  });
}
