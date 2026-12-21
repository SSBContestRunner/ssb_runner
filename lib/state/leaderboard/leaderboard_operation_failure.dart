import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_failure.dart';

/// Client-side machine reasons an operation stopped before an API result.
enum LeaderboardClientFailure {
  notSignedIn,
  alreadySignedIn,
  consentRequired,
  pendingDeletionRestricted,
  quotaExhausted,
  credentialStorageUnavailable,
  missingSessionToken,
  proofOfWorkFailed,
  invalidState,
  precheckFailed,
  latencyUnavailable,
  poolUnavailable,
  invalidTimeAnchor,
  timeAnchorBudgetExceeded,
  firstQuestionWindowMissed,
  submissionRejected,
  runVoided,
  invalidServerResult,
  endpointNotConfigured,
}

/// Machine failure surfaced by the leaderboard controllers.
///
/// Exactly one of [api] and [client] is normally set; [detail] carries a
/// non-sensitive machine hint such as a `RankedPrecheckFailure` name.
class LeaderboardOperationFailure {
  const new({this.api, this.client, this.detail});

  final LeaderboardApiFailure? api;
  final LeaderboardClientFailure? client;
  final String? detail;

  String get code => api?.code ?? client?.name ?? 'unknown';
  int? get statusCode => api?.statusCode;
  int? get retryAfterSeconds => api?.retryAfterSeconds;
  String? get rejectReason => api?.rejectReason;
  LeaderboardTransportFailure? get transport => api?.transportFailure;
  bool get isUnauthorized => api?.isUnauthorized ?? false;
  bool get isRateLimited => api?.isRateLimited ?? false;
}
