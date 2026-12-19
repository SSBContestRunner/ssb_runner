part of 'leaderboard_api_client.dart';

Future<LeaderboardPage> _fetchLeaderboard(
  LeaderboardApiClient client,
  LeaderboardBoardQuery query,
) {
  final call = _ApiCall(
    method: 'GET',
    path: _queryPath('leaderboards', _boardQueryParameters(query)),
    auth: _CallAuth.publicApi,
  );
  return _requestParsed(client, call, LeaderboardPage.fromJson);
}

Future<LeaderboardMine> _fetchMyRank(
  LeaderboardApiClient client,
  LeaderboardBoardQuery query,
) {
  final call = _ApiCall(
    method: 'GET',
    path: _queryPath('leaderboards/mine', _boardQueryParameters(query)),
  );
  return _requestParsed(client, call, LeaderboardMine.fromJson);
}

Map<String, String> _boardQueryParameters(LeaderboardBoardQuery query) {
  return <String, String>{
    ...query.dimensions.toQueryParameters(),
    'window': query.windowKey,
    'limit': '${query.limit}',
    if (query.cursor != null) 'cursor': query.cursor!,
  };
}
