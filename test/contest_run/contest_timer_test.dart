import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';

void main() {
  test('pause before start is a no-op and never fakes a pause', () {
    final timer = ContestTimer(onContestEnd: () {})..pause();

    expect(timer.isPaused, isFalse);
    expect(timer.pauseCount, 0);
    expect(timer.elapseTime, Duration.zero);
    expect(timer.totalDuration, Duration.zero);
  });

  test(
    'start freezes the duration and the ticker emits the elapsed time',
    () async {
      final ends = <int>[];
      final timer = ContestTimer(onContestEnd: () => ends.add(1));
      final ticks = <Duration>[];
      final subscription = timer.elapseTimeStream.listen(ticks.add);
      addTearDown(subscription.cancel);

      timer.start(1);

      expect(timer.totalDuration, const Duration(minutes: 1));
      expect(timer.elapseTime, Duration.zero);
      expect(timer.isPaused, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 1100));

      expect(timer.elapseTime.inMilliseconds, greaterThanOrEqualTo(1000));
      expect(ticks, isNotEmpty);
      expect(
        ends,
        isEmpty,
        reason: 'one second is far from the total duration',
      );
      timer.stop();
    },
  );

  test(
    'elapsed time reaching the frozen total ends the contest once',
    () async {
      var ended = 0;
      final timer = ContestTimer(onContestEnd: () => ended++);
      addTearDown(timer.stop);

      // A zero-minute run is the only way to reach the total without waiting a
      // real minute; the contract is "elapsed >= total ends the contest".
      timer.start(0);
      await Future<void>.delayed(const Duration(milliseconds: 1100));

      expect(ended, 1);
    },
  );

  test('pause freezes the clock and resume excludes the paused span', () async {
    final timer = ContestTimer(onContestEnd: () {});
    addTearDown(timer.stop);

    timer
      ..start(5)
      ..pause();

    expect(timer.isPaused, isTrue);
    expect(timer.pauseCount, 1);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(
      timer.pausedDurationIncludingCurrent.inMilliseconds,
      greaterThanOrEqualTo(100),
    );
    expect(timer.pausedDuration, Duration.zero);

    // A second pause during a pause must not double count.
    timer.pause();
    expect(timer.pauseCount, 1);

    timer.resume();
    expect(timer.isPaused, isFalse);
    expect(timer.pausedDuration.inMilliseconds, greaterThanOrEqualTo(100));
    expect(timer.pausedDurationIncludingCurrent, timer.pausedDuration);

    // Resume while running is a no-op.
    timer.resume();
    expect(timer.pauseCount, 1);
    expect(timer.pausedDuration.inMilliseconds, greaterThanOrEqualTo(100));
  });

  test('stop while paused folds the pause span into pausedDuration', () async {
    final timer = ContestTimer(onContestEnd: () {})
      ..start(5)
      ..pause();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    timer.stop();

    expect(timer.isPaused, isFalse);
    expect(timer.pausedDuration.inMilliseconds, greaterThanOrEqualTo(100));
    expect(timer.pausedDurationIncludingCurrent, timer.pausedDuration);
    expect(timer.pauseCount, 1);
  });
}
