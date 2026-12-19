import 'package:ssb_runner/state/leaderboard/leaderboard_json_reader.dart';

/// Local monotonic timestamps around one `start` request.
class LeaderboardRequestTiming {
  const new({required this.sentMonoMs, required this.receivedMonoMs});

  final int sentMonoMs;
  final int receivedMonoMs;
}

/// `POST /tickets/{ticketId}/start` response plus its round-trip sample.
class StartTicketResult {
  new _(Map<String, Object?> json, this.timing)
    : ticketId = LeaderboardJson.nonEmptyString(json['ticketId'], 'ticketId'),
      runId = LeaderboardJson.nonEmptyString(json['runId'], 'runId'),
      startedAt = LeaderboardJson.integer(json['startedAt'], 'startedAt'),
      serverNow = LeaderboardJson.integer(json['serverNow'], 'serverNow'),
      expiresAt = LeaderboardJson.integer(json['expiresAt'], 'expiresAt');

  factory fromJson(
    Map<String, Object?> json, {
    required LeaderboardRequestTiming timing,
  }) {
    LeaderboardJson.rejectUnknown(json, const {
      'ticketId',
      'runId',
      'startedAt',
      'serverNow',
      'expiresAt',
    }, 'start');
    return StartTicketResult._(json, timing);
  }

  final String ticketId;
  final String runId;
  final int startedAt;
  final int serverNow;
  final int expiresAt;
  final LeaderboardRequestTiming timing;
}

/// `POST /tickets/{ticketId}/abandon` response (200 confirmed or 202 pending).
class AbandonTicketResult {
  const new({
    required this.ticketId,
    required this.status,
    required this.consumedReason,
    required this.statusCode,
  });

  factory fromJson(int statusCode, Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {
      'ticketId',
      'status',
      'consumedReason',
    }, 'abandon');
    return AbandonTicketResult(
      ticketId: LeaderboardJson.nonEmptyString(json['ticketId'], 'ticketId'),
      status: LeaderboardJson.nonEmptyString(json['status'], 'status'),
      consumedReason: LeaderboardJson.nonEmptyString(
        json['consumedReason'],
        'consumedReason',
      ),
      statusCode: statusCode,
    );
  }

  final String ticketId;
  final String status;
  final String consumedReason;
  final int statusCode;

  bool get isConfirmed => statusCode == 200;
}
