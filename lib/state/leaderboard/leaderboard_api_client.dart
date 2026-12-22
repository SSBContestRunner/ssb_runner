import 'dart:convert';
import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_barrel.dart';

part 'leaderboard_api_account.dart';
part 'leaderboard_api_board.dart';
part 'leaderboard_api_result.dart';
part 'leaderboard_api_security.dart';
part 'leaderboard_api_ticket.dart';
part 'leaderboard_api_transport.dart';

/// Protocol v1 HTTP client with strict JSON decoding and no secret logging.
///
/// Request bodies are canonical JSON; failures never expose tokens, recovery
/// codes or response bodies. The client caches nothing, so every response is
/// treated as `no-store`.
class LeaderboardApiClient implements LeaderboardApi {
  new({
    required this.http,
    required this.endpoint,
    this.tokenProvider,
    MonotonicClock? monotonicClock,
  }) : clock = monotonicClock ?? SystemMonotonicClock();

  final LeaderboardHttpClient http;
  final LeaderboardEndpoint? endpoint;
  final Future<String?> Function()? tokenProvider;
  final MonotonicClock clock;

  @override
  LeaderboardDimensions fetchBoardDimensions() =>
      defaultLeaderboardDimensions();

  @override
  Future<LeaderboardChallenge> fetchChallenge({String purpose = 'standard'}) =>
      _fetchChallenge(this, purpose);

  @override
  Future<LeaderboardAuthResult> register(LeaderboardRegisterRequest request) =>
      _register(this, request);

  @override
  Future<LeaderboardAuthResult> recover({
    required String playerId,
    required String recoveryCode,
  }) => _recover(this, playerId, recoveryCode);

  @override
  Future<LeaderboardMe> getMe() => _getMe(this);

  @override
  Future<LeaderboardConsent> acceptConsent(String consentVersion) =>
      _acceptConsent(this, consentVersion);

  @override
  Future<LeaderboardTokenRefresh> rotateToken() => _rotateToken(this);

  @override
  Future<LeaderboardRevokeResult> revokeToken() => _revokeToken(this);

  @override
  Future<LeaderboardRecoveryRotation> rotateRecoveryCode(String recoveryCode) =>
      _rotateRecoveryCode(this, recoveryCode);

  @override
  Future<LeaderboardPrivacyResult> updatePrivacy({
    required bool hideCallsign,
    required String recoveryCode,
  }) => _updatePrivacy(
    this,
    hideCallsign: hideCallsign,
    recoveryCode: recoveryCode,
  );

  @override
  Future<LeaderboardMe> changeCallsign({
    required String callsign,
    required String recoveryCode,
  }) => _changeCallsign(this, callsign, recoveryCode);

  @override
  Future<LeaderboardClaimResult> submitClaim({
    required String callsign,
    required String evidenceRef,
  }) => _submitClaim(this, callsign, evidenceRef);

  @override
  Future<RankedTicket> issueTicket(String issueAttemptId) =>
      _issueTicket(this, issueAttemptId);

  @override
  Future<StartTicketResult> startTicket(String ticketId) =>
      _startTicket(this, ticketId);

  @override
  Future<AbandonTicketResult> abandonTicket(
    String ticketId, {
    String? reason,
    String? precheckReason,
  }) => _abandonTicket(this, ticketId, reason, precheckReason);

  @override
  Future<LeaderboardSubmitResult> submitResult(
    String runId,
    SubmissionPayload payload,
  ) => _submitResult(this, runId, payload);

  @override
  Future<LeaderboardRunResult> getResult(String runId) =>
      _getResult(this, runId);

  @override
  Future<LeaderboardRunDetail> getRunDetail(String runId) =>
      _getRunDetail(this, runId);

  @override
  Future<LeaderboardRunVisibilityResult> hideRun(
    String runId,
    String recoveryCode,
  ) => _setRunVisibility(this, runId, recoveryCode, 'hide');

  @override
  Future<LeaderboardRunVisibilityResult> unhideRun(
    String runId,
    String recoveryCode,
  ) => _setRunVisibility(this, runId, recoveryCode, 'unhide');

  @override
  Future<LeaderboardDeletionResult> deleteMe(String recoveryCode) =>
      _deleteMe(this, recoveryCode);

  @override
  Future<LeaderboardCancelDeletionResult> cancelDeletion({
    required String recoveryCode,
    String? playerId,
  }) => _cancelDeletion(this, recoveryCode, playerId);

  @override
  Future<LeaderboardPage> fetchLeaderboard(LeaderboardBoardQuery query) =>
      _fetchLeaderboard(this, query);

  @override
  Future<LeaderboardMine> fetchMyRank(LeaderboardBoardQuery query) =>
      _fetchMyRank(this, query);
}
