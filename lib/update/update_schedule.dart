import 'package:ssb_runner/update/update_runtime_state.dart';

const Duration _retryInterval = Duration(hours: 1);
const Duration _dailyInterval = Duration(hours: 24);
const int _maxDailyFailures = 3;

/// Whether a background timer should run a check now.
bool shouldAutoCheck({required int nowMs, required ChannelSchedule schedule}) {
  return nextAutoCheckDelay(nowMs: nowMs, schedule: schedule) == Duration.zero;
}

/// Time until the next background check is due.
Duration nextAutoCheckDelay({
  required int nowMs,
  required ChannelSchedule schedule,
}) {
  final failures = schedule.failures;
  final anchor = failures > 0
      ? schedule.lastFailureAt
      : (schedule.lastCheckAt == 0
            ? schedule.lastFailureAt
            : schedule.lastCheckAt);
  if (failures == 0 && schedule.lastCheckAt == 0 && anchor == 0) {
    return const Duration(seconds: 30);
  }
  final interval = failures > 0 && failures < _maxDailyFailures
      ? _retryInterval
      : _dailyInterval;
  final elapsed = nowMs - anchor;
  final remaining = interval.inMilliseconds - elapsed;
  if (remaining <= 0) {
    return Duration.zero;
  }
  return Duration(milliseconds: remaining);
}

/// Resets failure tracking and records a successful check time.
ChannelSchedule recordCheckSuccess(ChannelSchedule schedule, int nowMs) =>
    ChannelSchedule(lastCheckAt: nowMs);

/// Increments the failure counter and records when the attempt failed.
ChannelSchedule recordCheckFailure(ChannelSchedule schedule, int nowMs) =>
    ChannelSchedule(
      lastCheckAt: schedule.lastCheckAt,
      failures: schedule.failures + 1,
      lastFailureAt: nowMs,
    );
