import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';

void main() {
  test('copyWith keeps the fields it does not override', () {
    final base = ScoreData(count: 3, multiple: 2, score: 120);

    final updated = base.copyWith(score: 150);

    expect(updated.count, 3);
    expect(updated.multiple, 2);
    expect(updated.score, 150);

    final unchanged = base.copyWith();
    expect(unchanged.count, 3);
    expect(unchanged.multiple, 2);
    expect(unchanged.score, 120);
  });
}
