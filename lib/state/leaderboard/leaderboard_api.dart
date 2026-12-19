import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_account_models.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_failure.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_models.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_models.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_security_models.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_submit_models.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_ticket_models.dart';

export 'package:ssb_runner/state/leaderboard/leaderboard_account_models.dart';
export 'package:ssb_runner/state/leaderboard/leaderboard_api_failure.dart';
export 'package:ssb_runner/state/leaderboard/leaderboard_board_models.dart';
export 'package:ssb_runner/state/leaderboard/leaderboard_run_models.dart';
export 'package:ssb_runner/state/leaderboard/leaderboard_security_models.dart';
export 'package:ssb_runner/state/leaderboard/leaderboard_submit_models.dart';
export 'package:ssb_runner/state/leaderboard/leaderboard_ticket_models.dart';

/// Typed seam over Protocol v1 `/api/lb/v1` endpoints.
///
/// Every method throws [LeaderboardApiFailure] for transport failures, HTTP
/// errors and malformed responses. `submitResult` additionally returns 200,
/// 202 and 422 as a typed [LeaderboardSubmitResult].
abstract interface class LeaderboardApi {
  /// Default board dimensions of Protocol v1 (`CQ-WPX/run/standard/1800s`).
  LeaderboardDimensions fetchBoardDimensions();

  Future<LeaderboardChallenge> fetchChallenge({String purpose = 'standard'});

  Future<LeaderboardAuthResult> register(LeaderboardRegisterRequest request);

  Future<LeaderboardAuthResult> recover({
    required String playerId,
    required String recoveryCode,
  });

  Future<LeaderboardMe> getMe();

  Future<LeaderboardConsent> acceptConsent(String consentVersion);

  Future<LeaderboardTokenRefresh> rotateToken();

  Future<LeaderboardRevokeResult> revokeToken();

  Future<LeaderboardRecoveryRotation> rotateRecoveryCode(String recoveryCode);

  Future<LeaderboardPrivacyResult> updatePrivacy({
    required bool hideCallsign,
    required String recoveryCode,
  });

  Future<LeaderboardMe> changeCallsign({
    required String callsign,
    required String recoveryCode,
  });

  Future<LeaderboardClaimResult> submitClaim({
    required String callsign,
    required String evidenceRef,
  });

  Future<RankedTicket> issueTicket(String issueAttemptId);

  Future<StartTicketResult> startTicket(String ticketId);

  Future<AbandonTicketResult> abandonTicket(
    String ticketId, {
    String? reason,
    String? precheckReason,
  });

  Future<LeaderboardSubmitResult> submitResult(
    String runId,
    SubmissionPayload payload,
  );

  Future<LeaderboardRunResult> getResult(String runId);

  Future<LeaderboardRunDetail> getRunDetail(String runId);

  Future<LeaderboardRunVisibilityResult> hideRun(
    String runId,
    String recoveryCode,
  );

  Future<LeaderboardRunVisibilityResult> unhideRun(
    String runId,
    String recoveryCode,
  );

  Future<LeaderboardDeletionResult> deleteMe(String recoveryCode);

  Future<LeaderboardCancelDeletionResult> cancelDeletion({
    required String recoveryCode,
    String? playerId,
  });

  Future<LeaderboardPage> fetchLeaderboard(LeaderboardBoardQuery query);

  Future<LeaderboardMine> fetchMyRank(LeaderboardBoardQuery query);
}
