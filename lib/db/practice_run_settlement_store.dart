import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_detail_store.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/training/listening_review/practice_run_counts.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Writes the catalogue row of a completed run inside the settlement save.
class PracticeRunSettlementStore {
  const new(this.database);

  final AppDatabase database;

  Future<int> countCompleted() =>
      PracticeRunDetailStore(database).countCompleted();

  Future<void> saveCompletedRun({
    required TrainingRunMetadata run,
    required TrainingRunReview review,
    required List<QsoTableData> qsos,
    required DateTime endedAt,
  }) => _saveEntry(
    run: run,
    review: review,
    endedAt: endedAt,
    counts: practiceRunCountsWithReview(qsos, review),
  );

  /// Writes a summary-only catalogue row for a run without local QSO rows,
  /// such as a server-settled ranked run.
  Future<void> saveSummaryOnlyRun(TrainingRunReview review) async {
    if (review.metadata.runId.trim().isEmpty) return;
    await _saveEntry(
      run: review.metadata,
      review: review,
      endedAt: review.endedAt,
      counts: summaryOnlyPracticeRunCounts(review),
    );
  }

  Future<void> _saveEntry({
    required TrainingRunMetadata run,
    required TrainingRunReview review,
    required DateTime endedAt,
    required PracticeRunCounts counts,
  }) async {
    final entry = PracticeRunEntry(
      summary: PracticeRunSummary(
        runId: run.runId,
        schedule: PracticeRunSchedule(
          startedAtUtc: run.startedAt,
          endedAtUtc: endedAt,
        ),
        setup: PracticeRunSetup(
          contest: PracticeRunContest(
            contestId: run.contestId,
            contestName: run.contestName,
          ),
          modeId: run.modeId,
          difficultyId: run.difficultyId,
          source: PracticeRunSource.review,
        ),
        counts: counts,
      ),
      reviewJson: review.encode(),
    );
    await PracticeRunWriteStore(database).upsertEntry(entry, counts);
  }
}
