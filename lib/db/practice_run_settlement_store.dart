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
  }) async {
    final counts = practiceRunCountsWithReview(qsos, review);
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
