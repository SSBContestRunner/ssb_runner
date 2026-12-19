part of 'leaderboard_api_client.dart';

Future<RankedTicket> _issueTicket(
  LeaderboardApiClient client,
  String issueAttemptId,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'tickets',
    body: _jsonBytes(<String, Object?>{'issueAttemptId': issueAttemptId}),
  );
  return _requestParsed(client, call, RankedTicket.fromJson);
}

Future<StartTicketResult> _startTicket(
  LeaderboardApiClient client,
  String ticketId,
) async {
  final sentMonoMs = client.clock.nowMs();
  final call = _ApiCall(
    method: 'POST',
    path: 'tickets/$ticketId/start',
    body: _jsonBytes(const <String, Object?>{}),
  );
  final response = await _send(client, call);
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw _problemFor(response);
  }
  final json = _decodeObject(response);
  final receivedMonoMs = client.clock.nowMs();
  return _parseOrInvalid<StartTicketResult>(
    response.statusCode,
    () => StartTicketResult.fromJson(
      json,
      timing: LeaderboardRequestTiming(
        sentMonoMs: sentMonoMs,
        receivedMonoMs: receivedMonoMs,
      ),
    ),
  );
}

Future<AbandonTicketResult> _abandonTicket(
  LeaderboardApiClient client,
  String ticketId,
  String? reason,
  String? precheckReason,
) async {
  final body = <String, Object?>{
    'reason': ?reason,
    'precheckReason': ?precheckReason,
  };
  final call = _ApiCall(
    method: 'POST',
    path: 'tickets/$ticketId/abandon',
    body: _jsonBytes(body),
  );
  final response = await _send(client, call);
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw _problemFor(response);
  }
  final json = _decodeObject(response);
  return _parseOrInvalid<AbandonTicketResult>(
    response.statusCode,
    () => AbandonTicketResult.fromJson(response.statusCode, json),
  );
}
