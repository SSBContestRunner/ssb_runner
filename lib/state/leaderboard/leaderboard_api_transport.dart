part of 'leaderboard_api_client.dart';

enum _CallAuth { bearerApi, publicApi, entry }

/// Description of one HTTP call before headers and URI resolution.
class _ApiCall {
  const new({
    required this.method,
    required this.path,
    this.auth = _CallAuth.bearerApi,
    this.body,
  });

  final String method;
  final String path;
  final _CallAuth auth;
  final Uint8List? body;
}

Future<LeaderboardHttpResponse> _send(
  LeaderboardApiClient client,
  _ApiCall call,
) async {
  final endpoint = client.endpoint;
  if (endpoint == null) {
    throw LeaderboardApiFailure.endpointNotConfigured();
  }
  final uri = call.auth == _CallAuth.entry
      ? endpoint.resolveEntry(call.path)
      : endpoint.resolveApi(call.path);
  final headers = await _headersFor(client, call, endpoint);
  final request = LeaderboardHttpRequest(
    method: call.method,
    uri: uri,
    headers: headers,
    body: call.body,
  );
  try {
    return await client.http.send(request);
  } on LeaderboardTransportException catch (error) {
    throw LeaderboardApiFailure.transport(error.reason);
  }
}

Future<Map<String, String>> _headersFor(
  LeaderboardApiClient client,
  _ApiCall call,
  LeaderboardEndpoint endpoint,
) async {
  final headers = <String, String>{'accept': 'application/json'};
  if (call.body != null) {
    headers['content-type'] = 'application/json; charset=utf-8';
  }
  final needsBearer = call.auth == _CallAuth.bearerApi && !endpoint.usesCookies;
  if (!needsBearer) {
    return headers;
  }
  final token = await client.tokenProvider?.call();
  if (token == null || token.isEmpty) {
    throw LeaderboardApiFailure.missingCredential();
  }
  headers['authorization'] = 'Bearer $token';
  return headers;
}

Future<T> _requestParsed<T>(
  LeaderboardApiClient client,
  _ApiCall call,
  T Function(Map<String, Object?>) parser,
) async {
  final response = await _send(client, call);
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw _problemFor(response);
  }
  final json = _decodeObject(response);
  return _parseOrInvalid<T>(response.statusCode, () => parser(json));
}

Map<String, Object?> _decodeObject(LeaderboardHttpResponse response) {
  try {
    final text = utf8.decode(response.body);
    if (text.trim().isEmpty) {
      throw const FormatException('empty response body');
    }
    return LeaderboardJson.parseObject(text);
  } on FormatException {
    throw LeaderboardApiFailure.invalidResponse(response.statusCode);
  }
}

Map<String, Object?>? _tryDecodeObject(LeaderboardHttpResponse response) {
  try {
    return _decodeObject(response);
  } on LeaderboardApiFailure {
    return null;
  }
}

LeaderboardApiFailure _problemFor(LeaderboardHttpResponse response) {
  final json = _tryDecodeObject(response);
  return LeaderboardApiFailure(
    statusCode: response.statusCode,
    code: _problemCode(json),
    details: LeaderboardApiFailureDetails(
      rejectReason: _stringOrNull(json?['rejectReason']),
      retryAfterSeconds: _retryAfterFor(response, json),
      detail: _stringOrNull(json?['detail']),
    ),
  );
}

String _problemCode(Map<String, Object?>? json) {
  final value = json?['code'];
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return LeaderboardErrorCodes.unexpectedResponse;
}

String? _stringOrNull(Object? value) {
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return null;
}

int? _retryAfterFor(
  LeaderboardHttpResponse response,
  Map<String, Object?>? json,
) {
  final fromBody = json?['retryAfter'];
  if (fromBody is int && fromBody >= 0) {
    return fromBody;
  }
  final header = response.headers['retry-after'];
  if (header == null) {
    return null;
  }
  final parsed = int.tryParse(header.trim());
  if (parsed == null || parsed < 0) {
    return null;
  }
  return parsed;
}

T _parseOrInvalid<T>(int statusCode, T Function() parse) {
  try {
    return parse();
  } on FormatException {
    throw LeaderboardApiFailure.invalidResponse(statusCode);
  }
}

Uint8List _jsonBytes(Object body) =>
    Uint8List.fromList(utf8.encode(jsonEncode(body)));

Uint8List _submissionBytes(SubmissionPayload payload) =>
    _jsonBytes(payload.toPayloadMap());

String _queryPath(String path, Map<String, String> query) =>
    Uri(path: path, queryParameters: query).toString();
