import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/input/input_isolation.dart';

void main() {
  tearDown(() {
    while (reviewInputIsolated) {
      leaveReviewInputIsolation();
    }
  });

  test('isolation is off until a review route enters', () {
    expect(reviewInputIsolated, isFalse);
  });

  test('stacked review routes stay isolated until the last one leaves', () {
    enterReviewInputIsolation();
    expect(reviewInputIsolated, isTrue);

    enterReviewInputIsolation();
    leaveReviewInputIsolation();
    expect(reviewInputIsolated, isTrue);

    leaveReviewInputIsolation();
    expect(reviewInputIsolated, isFalse);
  });

  test('leaving more often than entering never goes negative', () {
    leaveReviewInputIsolation();
    leaveReviewInputIsolation();

    expect(reviewInputIsolated, isFalse);

    enterReviewInputIsolation();
    expect(reviewInputIsolated, isTrue);
  });
}
