import 'package:ssb_runner/state/leaderboard/leaderboard_json_reader.dart';

/// `POST /me/token/rotate` response.
///
/// Web cookie sessions receive only `tokenExpiresAt`; desktop bearer sessions
/// also receive the rotated [token].
class LeaderboardTokenRefresh {
  const new({required this.tokenExpiresAt, this.token});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {
      'token',
      'tokenExpiresAt',
    }, 'token');
    return LeaderboardTokenRefresh(
      tokenExpiresAt: LeaderboardJson.integer(
        json['tokenExpiresAt'],
        'tokenExpiresAt',
      ),
      token: LeaderboardJson.optionalText(json, 'token'),
    );
  }

  final int tokenExpiresAt;
  final String? token;
}

/// `POST /me/token/revoke` response.
class LeaderboardRevokeResult {
  const new({required this.revoked});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {'revoked'}, 'revoke');
    return LeaderboardRevokeResult(
      revoked: LeaderboardJson.boolean(json['revoked'], 'revoked'),
    );
  }

  final bool revoked;
}

/// `POST /me/recovery-code/rotate` response.
class LeaderboardRecoveryRotation {
  const new({
    required this.recoveryCode,
    required this.tokenExpiresAt,
    this.token,
  });

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {
      'recoveryCode',
      'token',
      'tokenExpiresAt',
    }, 'recovery rotation');
    return LeaderboardRecoveryRotation(
      recoveryCode: LeaderboardJson.nonEmptyString(
        json['recoveryCode'],
        'recoveryCode',
      ),
      tokenExpiresAt: LeaderboardJson.integer(
        json['tokenExpiresAt'],
        'tokenExpiresAt',
      ),
      token: LeaderboardJson.optionalText(json, 'token'),
    );
  }

  final String recoveryCode;
  final int tokenExpiresAt;
  final String? token;
}

/// `POST /me/privacy` response.
class LeaderboardPrivacyResult {
  const new({required this.hideCallsign});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {'hideCallsign'}, 'privacy');
    return LeaderboardPrivacyResult(
      hideCallsign: LeaderboardJson.boolean(
        json['hideCallsign'],
        'hideCallsign',
      ),
    );
  }

  final bool hideCallsign;
}

/// `POST /me/callsign/claim` response.
class LeaderboardClaimResult {
  const new({required this.claimId, required this.status});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {'claimId', 'status'}, 'claim');
    return LeaderboardClaimResult(
      claimId: LeaderboardJson.nonEmptyString(json['claimId'], 'claimId'),
      status: LeaderboardJson.nonEmptyString(json['status'], 'status'),
    );
  }

  final String claimId;
  final String status;
}

/// `DELETE /me` response.
class LeaderboardDeletionResult {
  const new({required this.status, required this.purgeAfter});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {
      'status',
      'purgeAfter',
    }, 'deletion');
    return LeaderboardDeletionResult(
      status: LeaderboardJson.nonEmptyString(json['status'], 'status'),
      purgeAfter: LeaderboardJson.integer(json['purgeAfter'], 'purgeAfter'),
    );
  }

  final String status;
  final int purgeAfter;
}

/// `POST /me/delete/cancel` response.
class LeaderboardCancelDeletionResult {
  const new({required this.status});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {'status'}, 'cancel deletion');
    return LeaderboardCancelDeletionResult(
      status: LeaderboardJson.nonEmptyString(json['status'], 'status'),
    );
  }

  final String status;
}

/// `POST /me/runs/{runId}/hide` and `unhide` response.
class LeaderboardRunVisibilityResult {
  const new({required this.runId, required this.visibility});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, const {
      'runId',
      'visibility',
    }, 'run visibility');
    return LeaderboardRunVisibilityResult(
      runId: LeaderboardJson.nonEmptyString(json['runId'], 'runId'),
      visibility: LeaderboardJson.nonEmptyString(
        json['visibility'],
        'visibility',
      ),
    );
  }

  final String runId;
  final String visibility;
}
