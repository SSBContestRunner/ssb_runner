import 'package:drift/drift.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/table/practice_run_table.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';

/// SQL predicate for the history list, counts and adjacent navigation.
Expression<bool> listeningReviewFilterExpression(
  PracticeRunTable row,
  PracticeRunFilter filter,
) {
  var expression = row.runId.isNotNull();
  final month = filter.month;
  if (month != null) {
    final range = month.utcRange();
    expression =
        expression &
        row.startedAtUtc.isBiggerOrEqualValue(range.startMs) &
        row.startedAtUtc.isSmallerThanValue(range.endMs);
  }
  final contest = filter.contestId;
  if (contest != null) {
    expression = expression & row.contestId.equals(contest);
  }
  final mode = filter.modeId;
  if (mode != null) {
    expression = expression & row.modeId.equals(mode);
  }
  final difficulty = filter.difficultyId;
  if (difficulty != null) {
    expression = expression & row.difficultyId.equals(difficulty);
  }
  if (filter.markedOnly) {
    expression = expression & row.markedRecordCount.isBiggerThanValue(0);
  }
  return expression;
}

PracticeRunSummary listeningReviewSummaryFromRow(PracticeRunTableData row) =>
    PracticeRunSummary(
      runId: row.runId,
      schedule: PracticeRunSchedule(
        startedAtUtc: row.startedAtUtc == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                row.startedAtUtc!,
                isUtc: true,
              ),
        startedAtEstimated: row.startedAtEstimated,
        endedAtUtc: row.endedAtUtc == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row.endedAtUtc!, isUtc: true),
      ),
      setup: PracticeRunSetup(
        contest: PracticeRunContest(
          contestId: row.contestId,
          contestName: row.contestName,
        ),
        modeId: row.modeId,
        difficultyId: row.difficultyId,
        source: PracticeRunSource.fromId(row.summarySource),
      ),
      counts: PracticeRunCounts(
        score: QsoScoreCounts(
          effective: row.effectiveQsoCount,
          correct: row.correctQsoCount,
        ),
        records: QsoRecordCounts(
          total: row.totalRecordCount,
          errors: row.errorRecordCount,
          marked: row.markedRecordCount,
        ),
      ),
    );

PracticeRunTableCompanion listeningReviewCompanionFromData(
  PracticeRunTableData row,
) => PracticeRunTableCompanion.insert(
  runId: row.runId,
  startedAtUtc: Value(row.startedAtUtc),
  startedAtEstimated: Value(row.startedAtEstimated),
  endedAtUtc: Value(row.endedAtUtc),
  contestId: Value(row.contestId),
  contestName: Value(row.contestName),
  modeId: Value(row.modeId),
  difficultyId: Value(row.difficultyId),
  reviewJson: Value(row.reviewJson),
  summarySource: row.summarySource,
  effectiveQsoCount: Value(row.effectiveQsoCount),
  correctQsoCount: Value(row.correctQsoCount),
  totalRecordCount: Value(row.totalRecordCount),
  errorRecordCount: Value(row.errorRecordCount),
  markedRecordCount: Value(row.markedRecordCount),
);

PracticeRunTableCompanion listeningReviewCompanionFrom(
  PracticeRunEntry entry,
  PracticeRunCounts counts,
) {
  final summary = entry.summary;
  return PracticeRunTableCompanion.insert(
    runId: summary.runId,
    startedAtUtc: Value(summary.schedule.startedAtUtc?.millisecondsSinceEpoch),
    startedAtEstimated: Value(summary.schedule.startedAtEstimated),
    endedAtUtc: Value(summary.schedule.endedAtUtc?.millisecondsSinceEpoch),
    contestId: Value(summary.setup.contest.contestId),
    contestName: Value(summary.setup.contest.contestName),
    modeId: Value(summary.setup.modeId),
    difficultyId: Value(summary.setup.difficultyId),
    reviewJson: Value(entry.reviewJson),
    summarySource: summary.setup.source.id,
    effectiveQsoCount: Value(counts.effectiveQsoCount),
    correctQsoCount: Value(counts.correctQsoCount),
    totalRecordCount: Value(counts.totalRecordCount),
    errorRecordCount: Value(counts.errorRecordCount),
    markedRecordCount: Value(counts.markedRecordCount),
  );
}
