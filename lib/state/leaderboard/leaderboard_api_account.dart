part of 'leaderboard_api_client.dart';

Future<LeaderboardChallenge> _fetchChallenge(
  LeaderboardApiClient client,
  String purpose,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'players/challenge',
    auth: _CallAuth.entry,
    body: _jsonBytes(<String, Object?>{'purpose': purpose}),
  );
  return _requestParsed(client, call, LeaderboardChallenge.fromJson);
}

Future<LeaderboardAuthResult> _register(
  LeaderboardApiClient client,
  LeaderboardRegisterRequest request,
) {
  final body = <String, Object?>{
    'callsign': request.callsign,
    'challenge': request.challenge,
    'powNonce': request.powNonce,
    'purpose': request.options.purpose,
    if (request.options.turnstileToken != null)
      'turnstileToken': request.options.turnstileToken,
  };
  final call = _ApiCall(
    method: 'POST',
    path: 'players',
    auth: _CallAuth.entry,
    body: _jsonBytes(body),
  );
  return _requestParsed(client, call, LeaderboardAuthResult.fromJson);
}

Future<LeaderboardAuthResult> _recover(
  LeaderboardApiClient client,
  String playerId,
  String recoveryCode,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/token/recover',
    auth: _CallAuth.entry,
    body: _jsonBytes(<String, Object?>{
      'playerId': playerId,
      'recoveryCode': recoveryCode,
    }),
  );
  return _requestParsed(client, call, LeaderboardAuthResult.fromJson);
}

Future<LeaderboardMe> _getMe(LeaderboardApiClient client) {
  const call = _ApiCall(method: 'GET', path: 'me');
  return _requestParsed(client, call, LeaderboardMe.fromJson);
}

Future<LeaderboardConsent> _acceptConsent(
  LeaderboardApiClient client,
  String consentVersion,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/consent',
    body: _jsonBytes(<String, Object?>{'consentVersion': consentVersion}),
  );
  return _requestParsed(client, call, LeaderboardConsent.fromJson);
}
