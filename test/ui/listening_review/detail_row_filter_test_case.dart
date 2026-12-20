import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/ui/listening_review/detail_row_filter.dart';

import '../../helpers/qso_result_fixture.dart';

void main() {
  final wrong = qsoResultFixture(callCorrect: false);
  final right = qsoResultFixture();

  test('every filter keeps its own rows', () {
    expect(detailRowMatches(wrong, DetailRowFilter.all, marked: false), isTrue);
    expect(detailRowMatches(right, DetailRowFilter.all, marked: true), isTrue);

    expect(
      detailRowMatches(wrong, DetailRowFilter.review, marked: false),
      isTrue,
    );
    expect(
      detailRowMatches(right, DetailRowFilter.review, marked: false),
      isFalse,
    );
    expect(
      detailRowMatches(right, DetailRowFilter.review, marked: true),
      isTrue,
    );

    expect(
      detailRowMatches(right, DetailRowFilter.marked, marked: true),
      isTrue,
    );
    expect(
      detailRowMatches(right, DetailRowFilter.marked, marked: false),
      isFalse,
    );

    expect(
      detailRowMatches(wrong, DetailRowFilter.errors, marked: false),
      isTrue,
    );
    expect(
      detailRowMatches(right, DetailRowFilter.errors, marked: true),
      isFalse,
    );

    expect(
      detailRowMatches(right, DetailRowFilter.correct, marked: false),
      isTrue,
    );
    expect(
      detailRowMatches(wrong, DetailRowFilter.correct, marked: false),
      isFalse,
    );
  });
}
