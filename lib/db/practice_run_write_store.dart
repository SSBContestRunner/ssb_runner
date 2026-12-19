import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/listening_review_queries.dart';
import 'package:ssb_runner/training/listening_review/practice_run_counts.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Catalogue persistence shared by settlement, migration and backup restore.
class PracticeRunWriteStore {
  const new(this.database);

  final AppDatabase database;

  Future<void> upsertEntry(
    PracticeRunEntry entry,
    PracticeRunCounts counts,
  ) async {
    await database
        .into(database.practiceRunTable)
        .insertOnConflictUpdate(listeningReviewCompanionFrom(entry, counts));
  }

  /// Recomputes the denormalised counts of [runId] from its QSO rows.
  Future<void> refreshCounts(String runId) async {
    final row = await (database.select(
      database.practiceRunTable,
    )..where((table) => table.runId.equals(runId))).getSingleOrNull();
    if (row == null) return;
    final qsos = await (database.select(
      database.qsoTable,
    )..where((table) => table.runId.equals(runId))).get();
    final snapshot = decodeStoredReview(row.reviewJson);
    final counts = snapshot == null
        ? practiceRunCountsFor(qsos)
        : practiceRunCountsWithReview(qsos, snapshot);
    final summary = listeningReviewSummaryFromRow(row).copyWithCounts(counts);
    await upsertEntry(
      PracticeRunEntry(summary: summary, reviewJson: row.reviewJson),
      counts,
    );
  }

  /// Rebuilds every row's counts from the QSO table, used after restore.
  Future<void> refreshAllCounts() async {
    final rows = await database.select(database.practiceRunTable).get();
    for (final row in rows) {
      await refreshCounts(row.runId);
    }
  }

  Future<void> deleteAllCatalog() =>
      database.delete(database.practiceRunTable).go();
}

TrainingRunReview? decodeStoredReview(String? json) {
  if (json == null || json.isEmpty) return null;
  try {
    return TrainingRunReview.decode(json);
  } on Object {
    return null;
  }
}
