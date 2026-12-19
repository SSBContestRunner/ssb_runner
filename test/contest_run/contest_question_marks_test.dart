import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/new/contest_question_marks.dart';

void main() {
  test('the mark starts unset and toggles both ways', () async {
    final marks = ContestQuestionMarks();
    addTearDown(marks.dispose);
    final seen = <bool>[];
    final subscription = marks.stream.listen(seen.add);
    addTearDown(subscription.cancel);

    expect(marks.marked, isFalse);

    marks.toggle();
    expect(marks.marked, isTrue);

    marks.toggle();
    expect(marks.marked, isFalse);

    await pumpEventQueue();
    expect(seen, [true, false]);
  });

  test('reset only emits when the mark was set', () async {
    final marks = ContestQuestionMarks();
    addTearDown(marks.dispose);
    final seen = <bool>[];
    final subscription = marks.stream.listen(seen.add);
    addTearDown(subscription.cancel);

    marks.reset();
    await pumpEventQueue();
    expect(seen, isEmpty);

    marks
      ..toggle()
      ..reset();
    expect(marks.marked, isFalse);

    await pumpEventQueue();
    expect(seen, [true, false]);
  });

  test('a disposed mark stops emitting', () async {
    final marks = ContestQuestionMarks()..dispose();
    await pumpEventQueue();

    expect(marks.toggle, returnsNormally);
    expect(marks.marked, isTrue);
  });
}
