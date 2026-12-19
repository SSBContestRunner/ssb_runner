part of 'leaderboard_api_client.dart';

Future<LeaderboardTokenRefresh> _rotateToken(LeaderboardApiClient client) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/token/rotate',
    body: _jsonBytes(const <String, Object?>{}),
  );
  return _requestParsed(client, call, LeaderboardTokenRefresh.fromJson);
}

Future<LeaderboardRevokeResult> _revokeToken(LeaderboardApiClient client) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/token/revoke',
    body: _jsonBytes(const <String, Object?>{}),
  );
  return _requestParsed(client, call, LeaderboardRevokeResult.fromJson);
}

Future<LeaderboardRecoveryRotation> _rotateRecoveryCode(
  LeaderboardApiClient client,
  String recoveryCode,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/recovery-code/rotate',
    body: _jsonBytes(<String, Object?>{'recoveryCode': recoveryCode}),
  );
  return _requestParsed(client, call, LeaderboardRecoveryRotation.fromJson);
}

Future<LeaderboardPrivacyResult> _updatePrivacy(
  LeaderboardApiClient client, {
  required bool hideCallsign,
  required String recoveryCode,
}) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/privacy',
    body: _jsonBytes(<String, Object?>{
      'hideCallsign': hideCallsign,
      'recoveryCode': recoveryCode,
    }),
  );
  return _requestParsed(client, call, LeaderboardPrivacyResult.fromJson);
}

Future<LeaderboardMe> _changeCallsign(
  LeaderboardApiClient client,
  String callsign,
  String recoveryCode,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/callsign',
    body: _jsonBytes(<String, Object?>{
      'callsign': callsign,
      'recoveryCode': recoveryCode,
    }),
  );
  return _requestParsed(client, call, LeaderboardMe.fromJson);
}

Future<LeaderboardClaimResult> _submitClaim(
  LeaderboardApiClient client,
  String callsign,
  String evidenceRef,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/callsign/claim',
    body: _jsonBytes(<String, Object?>{
      'callsign': callsign,
      'evidenceRef': evidenceRef,
    }),
  );
  return _requestParsed(client, call, LeaderboardClaimResult.fromJson);
}

Future<LeaderboardDeletionResult> _deleteMe(
  LeaderboardApiClient client,
  String recoveryCode,
) {
  final call = _ApiCall(
    method: 'DELETE',
    path: 'me',
    body: _jsonBytes(<String, Object?>{'recoveryCode': recoveryCode}),
  );
  return _requestParsed(client, call, LeaderboardDeletionResult.fromJson);
}

Future<LeaderboardCancelDeletionResult> _cancelDeletion(
  LeaderboardApiClient client,
  String recoveryCode,
  String? playerId,
) {
  final call = _buildCancelDeletionCall(recoveryCode, playerId);
  return _requestParsed(client, call, LeaderboardCancelDeletionResult.fromJson);
}

_ApiCall _buildCancelDeletionCall(String recoveryCode, String? playerId) {
  if (playerId != null) {
    return _ApiCall(
      method: 'POST',
      path: 'me/delete/cancel',
      auth: _CallAuth.entry,
      body: _jsonBytes(<String, Object?>{
        'playerId': playerId,
        'recoveryCode': recoveryCode,
      }),
    );
  }
  return _ApiCall(
    method: 'POST',
    path: 'me/delete/cancel',
    body: _jsonBytes(<String, Object?>{'recoveryCode': recoveryCode}),
  );
}
