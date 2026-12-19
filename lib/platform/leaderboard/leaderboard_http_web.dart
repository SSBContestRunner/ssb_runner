import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ssb_runner/platform/leaderboard/leaderboard_csrf.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http_rules.dart';
import 'package:web/web.dart' as web;

export 'leaderboard_http.dart';

/// Browser transport: same-origin `fetch` with `credentials: 'include'`.
///
/// The session token stays in the server-issued HttpOnly cookie; state-changing
/// requests echo the readable `lb_csrf` cookie in the `X-LB-CSRF` header.
class _WebLeaderboardHttpClient implements LeaderboardHttpClient {
  new({required this.timeouts, required this.limits, this.originOverride});

  final LeaderboardHttpTimeouts timeouts;
  final LeaderboardHttpLimits limits;
  final Uri? originOverride;

  @override
  Future<LeaderboardHttpResponse> send(LeaderboardHttpRequest request) async {
    final target = _resolveTarget(request.uri);
    if (!isAllowedLeaderboardUri(target)) {
      throw const LeaderboardTransportException(
        LeaderboardTransportFailure.insecure,
      );
    }
    final headers = _buildHeaders(request);
    final controller = web.AbortController();
    // dart2js disallows tear-offs of external JS interop methods.
    void abortRequest() => controller.abort();
    final timer = Timer(timeouts.overall, abortRequest);
    try {
      final response = await _fetch(target, request, headers, controller);
      return await _readResponse(response);
    } on LeaderboardTransportException {
      rethrow;
    } on Object catch (error) {
      _throwFetchError(controller, error);
    } finally {
      timer.cancel();
    }
  }

  web.Headers _buildHeaders(LeaderboardHttpRequest request) {
    final headers = web.Headers();
    for (final entry in request.headers.entries) {
      headers.set(entry.key, entry.value);
    }
    _applyCsrfHeader(request.method.toUpperCase(), headers);
    final body = request.body;
    if (body != null && !headers.has('content-type')) {
      headers.set('content-type', 'application/json; charset=utf-8');
    }
    return headers;
  }

  Future<web.Response> _fetch(
    Uri target,
    LeaderboardHttpRequest request,
    web.Headers headers,
    web.AbortController controller,
  ) {
    return web.window
        .fetch(
          target.toString().toJS,
          web.RequestInit(
            method: request.method.toUpperCase(),
            headers: headers,
            body: request.body?.toJS,
            credentials: 'include',
            redirect: 'error',
            signal: controller.signal,
          ),
        )
        .toDart;
  }

  Future<LeaderboardHttpResponse> _readResponse(web.Response response) async {
    final bytes = (await response.bytes().toDart).toDart;
    if (bytes.length > limits.maxBodyBytes) {
      throw const LeaderboardTransportException(
        LeaderboardTransportFailure.tooLarge,
      );
    }
    return LeaderboardHttpResponse(
      statusCode: response.status,
      headers: _readHeaders(response.headers),
      body: bytes,
    );
  }

  Never _throwFetchError(web.AbortController controller, Object error) {
    if (controller.signal.aborted) {
      throw LeaderboardTransportException(
        LeaderboardTransportFailure.timeout,
        cause: error,
      );
    }
    throw LeaderboardTransportException(
      LeaderboardTransportFailure.offline,
      cause: error,
    );
  }

  Uri _resolveTarget(Uri uri) {
    final origin = originOverride;
    if (origin != null) {
      return origin.resolveUri(uri);
    }
    if (uri.isAbsolute) {
      return uri;
    }
    return Uri.base.resolveUri(uri);
  }

  void _applyCsrfHeader(String method, web.Headers headers) {
    if (method == 'GET' || method == 'HEAD') {
      return;
    }
    final token = parseCsrfCookie(web.document.cookie);
    if (token != null) {
      headers.set(leaderboardCsrfHeaderName, token);
    }
  }

  Map<String, String> _readHeaders(web.Headers headers) {
    final result = <String, String>{};
    headers.callMethod<JSAny?>(
      'forEach'.toJS,
      ((JSString value, JSString name) {
        result[name.toDart.toLowerCase()] = value.toDart;
      }).toJS,
    );
    return result;
  }

  @override
  void close() {}
}

/// Creates the browser transport. [webOriginOverride] resolves relative paths
/// against a fixed origin for staging builds and tests.
LeaderboardHttpClient createLeaderboardHttpClient({
  LeaderboardHttpTimeouts timeouts = const LeaderboardHttpTimeouts(),
  LeaderboardHttpLimits limits = const LeaderboardHttpLimits(),
  Uri? webOriginOverride,
}) => _WebLeaderboardHttpClient(
  timeouts: timeouts,
  limits: limits,
  originOverride: webOriginOverride,
);
