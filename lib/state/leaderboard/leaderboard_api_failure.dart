import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';

/// Machine error codes shared by the leaderboard API and state layer.
abstract final class LeaderboardErrorCodes {
  static const String unauthorized = 'unauthorized';
  static const String forbidden = 'forbidden';
  static const String notFound = 'not_found';
  static const String rateLimited = 'rate_limited';
  static const String missingCredential = 'missing_credential';
  static const String endpointNotConfigured = 'endpoint_not_configured';
  static const String invalidResponse = 'invalid_response';
  static const String unexpectedResponse = 'unexpected_response';
  static const String invalidQuery = 'invalid_query';
  static const String accountPendingDeletion = 'account_pending_deletion';
  static const String accountBanned = 'account_banned';
  static const String notCommitted = 'not_committed';
  static const String outcomeUnknown = 'outcome_unknown';
  static const String payloadTooLarge = 'payload_too_large';
  static const String malformedPayload = 'malformed_payload';
  static const String semanticRejection = 'semantic_rejection';
  static const String malformedAttemptsExceeded = 'malformed_attempts_exceeded';
  static const String abandoned = 'abandoned';
  static const String runPayloadConflict = 'run_payload_conflict';
  static const String runMismatch = 'run_mismatch';
  static const String ticketExpired = 'ticket_expired';
  static const String ticketVoided = 'ticket_voided';
  static const String serviceFrozen = 'service_frozen';
}

/// Optional details and transport classification of a failed API call.
class LeaderboardApiFailureDetails {
  const new({
    this.rejectReason,
    this.retryAfterSeconds,
    this.detail,
    this.transportFailure,
  });

  final String? rejectReason;
  final int? retryAfterSeconds;
  final String? detail;
  final LeaderboardTransportFailure? transportFailure;
}

/// Machine-readable failure of one leaderboard API call.
///
/// HTTP errors keep the response status and decoded problem `code`; transport
/// failures use status `0` and carry [transportFailure]. Neither [toString]
/// nor [detail] ever includes request credentials or response bodies.
class LeaderboardApiFailure implements Exception {
  const new({
    required this.statusCode,
    required this.code,
    this.details = const LeaderboardApiFailureDetails(),
  });

  factory missingCredential() => const LeaderboardApiFailure(
    statusCode: 0,
    code: LeaderboardErrorCodes.missingCredential,
  );

  factory endpointNotConfigured() => const LeaderboardApiFailure(
    statusCode: 0,
    code: LeaderboardErrorCodes.endpointNotConfigured,
  );

  factory transport(LeaderboardTransportFailure reason) {
    return LeaderboardApiFailure(
      statusCode: 0,
      code: reason.name,
      details: LeaderboardApiFailureDetails(transportFailure: reason),
    );
  }

  factory invalidResponse(int statusCode) {
    return LeaderboardApiFailure(
      statusCode: statusCode,
      code: LeaderboardErrorCodes.invalidResponse,
    );
  }

  /// HTTP status, or `0` when the request never produced a response.
  final int statusCode;

  /// Machine code from the problem body, a transport failure name or one of
  /// the client-side [LeaderboardErrorCodes].
  final String code;
  final LeaderboardApiFailureDetails details;

  String? get rejectReason => details.rejectReason;
  int? get retryAfterSeconds => details.retryAfterSeconds;
  String? get detail => details.detail;
  LeaderboardTransportFailure? get transportFailure => details.transportFailure;

  bool get isTransport => transportFailure != null;
  bool get isUnauthorized =>
      statusCode == 401 || code == LeaderboardErrorCodes.missingCredential;
  bool get isRateLimited =>
      statusCode == 429 || code == LeaderboardErrorCodes.rateLimited;
  bool get isPendingDeletion =>
      code == LeaderboardErrorCodes.accountPendingDeletion;
  bool get isEndpointNotConfigured =>
      code == LeaderboardErrorCodes.endpointNotConfigured;

  @override
  String toString() => 'LeaderboardApiFailure($statusCode, $code)';
}
