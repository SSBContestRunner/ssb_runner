import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_operation_failure.dart';

/// Session lifecycle states of the leaderboard account.
enum LeaderboardAccountStatus {
  initial,
  loading,
  signedOut,
  signedIn,
  unavailable,
}

/// Profile and deletion flags loaded from `GET /me`.
class LeaderboardAccountSnapshot {
  const new({this.me, this.pendingDeletion = false, this.purgeAfter});

  final LeaderboardMe? me;
  final bool pendingDeletion;
  final int? purgeAfter;
}

/// One-time recovery material shown after register, recover or code rotation.
///
/// [playerId] is null only on Web when a page reload erased the in-memory
/// identity learned from the initial auth response. Never persisted or logged.
class LeaderboardRecoveryInfo {
  const new({
    required this.playerId,
    required this.publicId,
    required this.recoveryCode,
  });

  final String? playerId;
  final String publicId;
  final String recoveryCode;
}

/// Immutable account state read by the leaderboard UI.
class LeaderboardAccountState {
  const new({
    required this.status,
    required this.snapshot,
    this.failure,
    this.recoveryInfo,
  });

  final LeaderboardAccountStatus status;
  final LeaderboardAccountSnapshot snapshot;
  final LeaderboardOperationFailure? failure;
  final LeaderboardRecoveryInfo? recoveryInfo;

  LeaderboardMe? get me => snapshot.me;
  bool get pendingDeletion => snapshot.pendingDeletion;
  int? get purgeAfter => snapshot.purgeAfter;
  LeaderboardQuota? get quota => me?.quota;
  RankedTicket? get currentTicket => me?.currentTicket;
  bool get isSignedIn =>
      status == LeaderboardAccountStatus.signedIn && me != null;
  bool get consentAccepted => me?.consentVersion == kConsentVersion;
  bool get consentRequired => isSignedIn && !consentAccepted;
  bool get hasRecoveryInfo => recoveryInfo != null;

  /// Whether tickets and uploads are blocked until deletion is cancelled.
  bool get restrictedByDeletion => pendingDeletion;
}
