import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/session_random.dart';

void main() {
  test('the same seed produces identical draws', () {
    final first = SessionRandom(1234);
    final second = SessionRandom(1234);

    for (var index = 0; index < 100; index++) {
      expect(first.nextCallsignIndex(1000), second.nextCallsignIndex(1000));
      expect(first.nextExchange(3000), second.nextExchange(3000));
      expect(first.nextPhonicType(3), second.nextPhonicType(3));
      expect(first.nextAudioUnit(), second.nextAudioUnit());
    }
  });

  test('different seeds diverge', () {
    final first = SessionRandom(1);
    final second = SessionRandom(2);

    final firstDraws = List.generate(50, (_) => first.nextCallsignIndex(1000));
    final secondDraws = List.generate(
      50,
      (_) => second.nextCallsignIndex(1000),
    );

    expect(firstDraws, isNot(equals(secondDraws)));
  });

  test('audio draws do not shift the question sequence', () {
    final baseline = SessionRandom(99);
    final disturbed = SessionRandom(99);

    for (var index = 0; index < 10; index++) {
      disturbed.nextAudioUnit();
    }

    for (var index = 0; index < 100; index++) {
      expect(
        disturbed.nextCallsignIndex(1000),
        baseline.nextCallsignIndex(1000),
      );
    }
  });

  test('question draws do not shift the audio sequence', () {
    final baseline = SessionRandom(7);
    final disturbed = SessionRandom(7);

    for (var index = 0; index < 10; index++) {
      disturbed
        ..nextCallsignIndex(50)
        ..nextExchange(50)
        ..nextPhonicType(3);
    }

    for (var index = 0; index < 100; index++) {
      expect(disturbed.nextAudioUnit(), baseline.nextAudioUnit());
    }
  });

  test('draws stay in range and are seed-reproducible', () {
    final first = SessionRandom(0);
    final second = SessionRandom(0);

    for (var index = 0; index < 200; index++) {
      final value = first.nextCallsignIndex(37);
      expect(value, inInclusiveRange(0, 36));
      expect(second.nextCallsignIndex(37), value);
      expect(first.nextExchange(9), inInclusiveRange(1, 9));
    }
    for (var index = 0; index < 50; index++) {
      final unit = first.nextAudioUnit();
      expect(unit, greaterThanOrEqualTo(0));
      expect(unit, lessThan(1));
    }
    expect(SessionRandom(9).nextPhonicType(1), 0);
  });

  test('non-positive bounds are rejected', () {
    final random = SessionRandom(3);

    expect(() => random.nextPhonicType(0), throwsArgumentError);
    expect(() => random.nextPhonicType(-4), throwsArgumentError);
  });
}
