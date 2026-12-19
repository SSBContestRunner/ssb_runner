import 'dart:async';
import 'dart:math' as math;

/// Same-process monotonic millisecond clock.
abstract interface class MonotonicClock {
  int nowMs();
}

/// Production clock backed by a single started [Stopwatch].
class SystemMonotonicClock implements MonotonicClock {
  new() : _stopwatch = Stopwatch()..start();

  final Stopwatch _stopwatch;

  @override
  int nowMs() => _stopwatch.elapsedMilliseconds;
}

/// Timer seam for bounded polls and backoff retries.
abstract interface class LeaderboardScheduler {
  /// Runs [callback] once after [delay]; callbacks are allowed to be async.
  void schedule(Duration delay, Future<void> Function() callback);

  /// Cancels every pending callback (used on dispose and state resets).
  void cancelAll();
}

/// Production scheduler backed by [Timer].
class TimerLeaderboardScheduler implements LeaderboardScheduler {
  final Set<Timer> _timers = <Timer>{};

  @override
  void schedule(Duration delay, Future<void> Function() callback) {
    late final Timer timer;
    timer = Timer(delay, () {
      _timers.remove(timer);
      unawaited(callback());
    });
    _timers.add(timer);
  }

  @override
  void cancelAll() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
  }
}

/// Bounded exponential backoff policy for start and submit retries.
class LeaderboardRetryPolicy {
  const new({
    this.maxAttempts = 4,
    this.baseDelay = const Duration(milliseconds: 500),
    this.maxDelay = const Duration(seconds: 8),
  });

  /// Maximum attempts including the first one.
  final int maxAttempts;
  final Duration baseDelay;
  final Duration maxDelay;

  /// Delay before [attempt] (1-based); the first retry waits [baseDelay].
  Duration delayForAttempt(int attempt) {
    final exponent = math.min(math.max(attempt - 1, 0), 10);
    final scaled = baseDelay * (1 << exponent);
    return scaled > maxDelay ? maxDelay : scaled;
  }
}
