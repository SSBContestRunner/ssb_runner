import 'package:ssb_runner/db/app_database.dart';

/// A single QSO record's error and review flags.
class QsoReviewFlags {
  const new({required this.hasError, required this.isMarked});

  final bool hasError;
  final bool isMarked;

  bool get needsReview => hasError || isMarked;
}

QsoReviewFlags qsoReviewFlagsOf(QsoTableData qso) => QsoReviewFlags(
  hasError:
      qso.callsign != qso.callsignCorrect ||
      qso.exchange != qso.exchangeCorrect,
  isMarked: qso.isMarked,
);
