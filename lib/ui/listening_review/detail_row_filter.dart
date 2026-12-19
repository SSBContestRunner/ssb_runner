import 'package:ssb_runner/training/listening_review/qso_result.dart';

enum DetailRowFilter { all, review, marked, errors, correct }

bool detailRowMatches(
  QsoResult row,
  DetailRowFilter filter, {
  required bool marked,
}) => switch (filter) {
  DetailRowFilter.all => true,
  DetailRowFilter.review => row.hasError || marked,
  DetailRowFilter.marked => marked,
  DetailRowFilter.errors => row.hasError,
  DetailRowFilter.correct => !row.hasError,
};
