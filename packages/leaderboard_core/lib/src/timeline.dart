import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/events.dart';
import 'package:leaderboard_core/src/pack.dart';

/// Machine codes returned by [validateTimeline].
const String kTimelineCodeNotStarted = 'not_started';
const String kTimelineCodeTimelineInvalid = 'timeline_invalid';
const String kTimelineCodeEventInvalid = 'event_invalid';
const String kTimelineCodeExpired = 'expired';
const String kTimelineCodePackHashMismatch = 'pack_hash_mismatch';
const String kTimelineCodeServerIntegrity = 'server_integrity';

/// Inputs for the Protocol v1 §5 timeline validation.
///
/// The caller guarantees the structural invariants that precede timeline
/// validation (sorted unique ordinals, `1 <= served <= packLength`,
/// `answers <= served`, integer `finishedAtMs`). Only the wall clock [now] is
/// supplied by the caller.
class TimelineInput {
  const new({
    required this.issuedAt,
    required this.expiresAt,
    required this.now,
    required this.finishedAtMs,
    required this.served,
    required this.answers,
    required this.pack,
    this.startedAt,
    this.ticketPackHash,
    this.payloadPackHash,
    this.durationMs = kDurationMs,
  });

  final int issuedAt;

  /// Null when the ticket was never started.
  final int? startedAt;
  final int expiresAt;
  final int now;
  final int finishedAtMs;
  final List<ServedEvent> served;
  final List<AnswerEvent> answers;
  final RankedPack pack;

  /// Ticket face pack hash; compared against the client payload and pack.
  final String? ticketPackHash;

  /// Client payload pack hash; compared against the ticket and pack.
  final String? payloadPackHash;
  final int durationMs;
}

/// Result of [validateTimeline].
class TimelineResult {
  const new accepted() : ok = true, code = null, message = null;

  const new rejected(this.code, [this.message]) : ok = false;

  final bool ok;

  /// Machine code (`not_started`, `timeline_invalid`, `event_invalid`,
  /// `expired`, `pack_hash_mismatch`, `server_integrity`) when [ok] is false.
  final String? code;
  final String? message;
}

/// Validates one submission timeline using Protocol v1 §5 rules.
///
/// Checks run in the frozen order: start anchor, wall-clock bounds, logical
/// end, first served bound, event range and upper bound, served continuity and
/// minimum serve gaps, answer bounds and minimum answer durations, then pack
/// hash consistency.
TimelineResult validateTimeline(TimelineInput input) {
  final startedAt = input.startedAt;
  if (startedAt == null) {
    return const TimelineResult.rejected(kTimelineCodeNotStarted);
  }
  if (startedAt < input.issuedAt ||
      startedAt > input.issuedAt + kStartGraceMs) {
    return const TimelineResult.rejected(kTimelineCodeServerIntegrity);
  }
  final relativeNow = input.now - startedAt;
  if (input.now < startedAt + input.durationMs - kClockToleranceMs) {
    return const TimelineResult.rejected(
      kTimelineCodeTimelineInvalid,
      'wall clock is earlier than the duration lower bound',
    );
  }
  if (input.now > input.expiresAt) {
    return const TimelineResult.rejected(kTimelineCodeExpired);
  }
  if (input.finishedAtMs != input.durationMs ||
      input.finishedAtMs > relativeNow + kClockToleranceMs) {
    return const TimelineResult.rejected(
      kTimelineCodeTimelineInvalid,
      'finishedAtMs does not match the logical end',
    );
  }
  if (input.served.isEmpty) {
    return const TimelineResult.rejected(kTimelineCodeEventInvalid);
  }
  if (input.served.first.atMs > kFirstServedMaxMs) {
    return const TimelineResult.rejected(
      kTimelineCodeTimelineInvalid,
      'first served event exceeds the start grace',
    );
  }
  final eventRange = _checkEventRange(input, relativeNow);
  if (eventRange != null) {
    return eventRange;
  }
  final servedCheck = _checkServed(input);
  if (servedCheck != null) {
    return servedCheck;
  }
  final answerCheck = _checkAnswers(input);
  if (answerCheck != null) {
    return answerCheck;
  }
  return _checkPackHashes(input);
}

TimelineResult? _checkEventRange(TimelineInput input, int relativeNow) {
  for (final event in input.served) {
    if (event.atMs < 0 || event.atMs >= input.finishedAtMs) {
      return const TimelineResult.rejected(
        kTimelineCodeEventInvalid,
        'served event outside [0, finishedAtMs)',
      );
    }
    if (event.atMs > relativeNow + kClockToleranceMs) {
      return const TimelineResult.rejected(
        kTimelineCodeEventInvalid,
        'served event is ahead of the server clock',
      );
    }
  }
  for (final answer in input.answers) {
    if (answer.atMs < 0 || answer.atMs >= input.finishedAtMs) {
      return const TimelineResult.rejected(
        kTimelineCodeEventInvalid,
        'answer event outside [0, finishedAtMs)',
      );
    }
    if (answer.atMs > relativeNow + kClockToleranceMs) {
      return const TimelineResult.rejected(
        kTimelineCodeEventInvalid,
        'answer event is ahead of the server clock',
      );
    }
  }
  return null;
}

TimelineResult? _checkServed(TimelineInput input) {
  final served = input.served;
  if (served.length > input.pack.packLength) {
    return const TimelineResult.rejected(
      kTimelineCodeEventInvalid,
      'served exceeds pack length',
    );
  }
  for (var index = 0; index < served.length; index++) {
    final event = served[index];
    if (event.ordinal != index) {
      return const TimelineResult.rejected(
        kTimelineCodeEventInvalid,
        'served ordinals must be 0..n-1 without gaps',
      );
    }
    if (index > 0) {
      final gap = event.atMs - served[index - 1].atMs;
      if (gap < input.pack.items[index - 1].minServeMs) {
        return const TimelineResult.rejected(
          kTimelineCodeTimelineInvalid,
          'served gap is shorter than minServeMs',
        );
      }
    }
  }
  return null;
}

TimelineResult? _checkAnswers(TimelineInput input) {
  final served = input.served;
  var previousOrdinal = -1;
  for (final answer in input.answers) {
    final ordinal = answer.ordinal;
    if (ordinal < 0 || ordinal >= served.length || ordinal <= previousOrdinal) {
      return const TimelineResult.rejected(
        kTimelineCodeEventInvalid,
        'answer ordinals must be in-range, unique and ascending',
      );
    }
    previousOrdinal = ordinal;
    final servedAt = served[ordinal].atMs;
    final item = input.pack.items[ordinal];
    if (answer.atMs < servedAt + item.minAnswerMs) {
      return const TimelineResult.rejected(
        kTimelineCodeTimelineInvalid,
        'answer is shorter than minAnswerMs',
      );
    }
    final nextServedAt = ordinal + 1 < served.length
        ? served[ordinal + 1].atMs
        : input.finishedAtMs;
    if (answer.atMs >= nextServedAt) {
      return const TimelineResult.rejected(
        kTimelineCodeTimelineInvalid,
        'answer is not earlier than the next served event',
      );
    }
  }
  return null;
}

TimelineResult _checkPackHashes(TimelineInput input) {
  final ticketHash = input.ticketPackHash;
  final payloadHash = input.payloadPackHash;
  if (ticketHash != null && payloadHash != null && payloadHash != ticketHash) {
    return const TimelineResult.rejected(kTimelineCodePackHashMismatch);
  }
  if (ticketHash != null && ticketHash != input.pack.packHash) {
    return const TimelineResult.rejected(
      kTimelineCodeServerIntegrity,
      'ticket packHash does not match the loaded pack',
    );
  }
  if (payloadHash != null && payloadHash != input.pack.packHash) {
    return const TimelineResult.rejected(kTimelineCodePackHashMismatch);
  }
  return const TimelineResult.accepted();
}
