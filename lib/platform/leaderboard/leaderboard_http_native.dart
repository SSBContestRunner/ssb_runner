import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http_rules.dart';

export 'leaderboard_http.dart';

/// Desktop transport over `dart:io` with bounded timeouts and no redirects.
///
/// The default client is built lazily behind an injectable seam so tests can
/// exercise every branch on the VM without real network access.
class IoLeaderboardHttpClient implements LeaderboardHttpClient {
  new({
    HttpClient? client,
    this.timeouts = const LeaderboardHttpTimeouts(),
    this.limits = const LeaderboardHttpLimits(),
  }) : _client = client ?? _buildClient(timeouts);

  final HttpClient _client;
  final LeaderboardHttpTimeouts timeouts;
  final LeaderboardHttpLimits limits;

  static HttpClient _buildClient(LeaderboardHttpTimeouts timeouts) =>
      HttpClient()
        ..connectionTimeout = timeouts.connect
        ..idleTimeout = timeouts.idle;

  @override
  Future<LeaderboardHttpResponse> send(LeaderboardHttpRequest request) async {
    if (!isAllowedLeaderboardUri(request.uri)) {
      throw const LeaderboardTransportException(
        LeaderboardTransportFailure.insecure,
      );
    }
    try {
      return await _send(request).timeout(timeouts.overall);
    } on LeaderboardTransportException {
      rethrow;
    } on TimeoutException catch (error) {
      throw LeaderboardTransportException(
        LeaderboardTransportFailure.timeout,
        cause: error,
      );
    } on SocketException catch (error) {
      throw LeaderboardTransportException(
        LeaderboardTransportFailure.offline,
        cause: error,
      );
    } on HandshakeException catch (error) {
      throw LeaderboardTransportException(
        LeaderboardTransportFailure.offline,
        cause: error,
      );
    } on Object catch (error) {
      throw LeaderboardTransportException(
        LeaderboardTransportFailure.http,
        cause: error,
      );
    }
  }

  Future<LeaderboardHttpResponse> _send(LeaderboardHttpRequest request) async {
    final httpRequest = await _client
        .openUrl(request.method, request.uri)
        .timeout(timeouts.connect);
    httpRequest.followRedirects = false;
    _applyHeaders(httpRequest, request.headers);
    final body = request.body;
    if (body != null) {
      httpRequest
        ..contentLength = body.length
        ..add(body);
    }
    final response = await httpRequest.close().timeout(timeouts.idle);
    return await _readResponse(response);
  }

  void _applyHeaders(HttpClientRequest target, Map<String, String> headers) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == HttpHeaders.contentLengthHeader) {
        continue;
      }
      target.headers.set(entry.key, entry.value);
    }
  }

  Future<LeaderboardHttpResponse> _readResponse(
    HttpClientResponse response,
  ) async {
    if (response.contentLength > limits.maxBodyBytes) {
      throw const LeaderboardTransportException(
        LeaderboardTransportFailure.tooLarge,
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeouts.idle)) {
      builder.add(chunk);
      if (builder.length > limits.maxBodyBytes) {
        throw const LeaderboardTransportException(
          LeaderboardTransportFailure.tooLarge,
        );
      }
    }
    return LeaderboardHttpResponse(
      statusCode: response.statusCode,
      headers: _lowercaseHeaders(response.headers),
      body: builder.takeBytes(),
    );
  }

  Map<String, String> _lowercaseHeaders(HttpHeaders headers) {
    final result = <String, String>{};
    headers.forEach((name, values) {
      result[name.toLowerCase()] = values.join(',');
    });
    return result;
  }

  @override
  void close() => _client.close(force: true);
}

/// Creates the native transport. [webOriginOverride] only affects web builds.
LeaderboardHttpClient createLeaderboardHttpClient({
  LeaderboardHttpTimeouts timeouts = const LeaderboardHttpTimeouts(),
  LeaderboardHttpLimits limits = const LeaderboardHttpLimits(),
  Uri? webOriginOverride,
}) => IoLeaderboardHttpClient(timeouts: timeouts, limits: limits);
