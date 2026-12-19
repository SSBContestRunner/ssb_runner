import 'package:ssb_runner/state/leaderboard/leaderboard_run_models.dart';

/// Outcome category of `POST /runs/{runId}/result`.
enum LeaderboardSubmitOutcome { settled, pending, rejected }

/// Terminal 422 rejection body (`semantic_rejection` or malformed limit).
class LeaderboardRejection {
  const new({required this.code, this.rejectReason});

  final String code;
  final String? rejectReason;
}

/// Accepted 200 settlement body plus its idempotent replay marker.
class LeaderboardSettledAck {
  const new({required this.runResult, required this.duplicate});

  final LeaderboardRunResult runResult;
  final bool duplicate;
}

/// Typed result of a submission attempt.
///
/// 200 maps to [LeaderboardSubmitOutcome.settled], 202 to `.pending` and 422
/// to `.rejected`. Every other status or transport failure is thrown as a
/// `LeaderboardApiFailure` by the API client.
class LeaderboardSubmitResult {
  const new({
    required this.outcome,
    this.settled,
    this.rejected,
    this.retryAfterSeconds,
  });

  final LeaderboardSubmitOutcome outcome;
  final LeaderboardSettledAck? settled;
  final LeaderboardRejection? rejected;
  final int? retryAfterSeconds;
}
