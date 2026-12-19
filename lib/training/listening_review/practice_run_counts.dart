import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/qso_review_flags.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Aggregate counts for one run's stored QSO rows.
PracticeRunCounts practiceRunCountsFor(
  List<QsoTableData> qsos, {
  int? effectiveOverride,
  int? correctOverride,
}) {
  final unique = uniqueQsos(qsos);
  final uniqueCorrect = unique
      .where(
        (qso) =>
            qso.callsign == qso.callsignCorrect &&
            qso.exchange == qso.exchangeCorrect,
      )
      .length;
  final errors = qsos.where((qso) => qsoReviewFlagsOf(qso).hasError).length;
  final marked = qsos.where((qso) => qso.isMarked).length;
  return PracticeRunCounts(
    score: QsoScoreCounts(
      effective: effectiveOverride ?? unique.length,
      correct: correctOverride ?? uniqueCorrect,
    ),
    records: QsoRecordCounts(
      total: qsos.length,
      errors: errors,
      marked: marked,
    ),
  );
}

/// Counts for a review snapshot that has no stored QSO detail rows.
PracticeRunCounts summaryOnlyPracticeRunCounts(TrainingRunReview review) {
  final wrong = review.qsoCount - review.correctCount;
  return PracticeRunCounts(
    score: QsoScoreCounts(
      effective: review.qsoCount,
      correct: review.correctCount,
    ),
    records: QsoRecordCounts(errors: wrong < 0 ? 0 : wrong),
  );
}

/// Counts for a review snapshot linked to its detail rows.
PracticeRunCounts practiceRunCountsWithReview(
  List<QsoTableData> qsos,
  TrainingRunReview review,
) => qsos.isEmpty
    ? summaryOnlyPracticeRunCounts(review)
    : practiceRunCountsFor(
        qsos,
        effectiveOverride: review.qsoCount,
        correctOverride: review.correctCount,
      );
