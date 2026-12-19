import 'dart:convert';
import 'dart:typed_data';

/// Machine-readable transport failure categories.
///
/// UI copy is localized by the presentation layer; the transport never returns
/// translated text and never exposes request credentials or payloads.
enum LeaderboardTransportFailure { offline, timeout, http, insecure, tooLarge }

/// Translation-free transport failure thrown by every client implementation.
class LeaderboardTransportException implements Exception {
  const new(this.reason, {this.cause});

  /// Category the caller switches on to choose user-facing guidance.
  final LeaderboardTransportFailure reason;

  /// Original low-level error, kept for diagnostics and never logged with
  /// request headers or bodies.
  final Object? cause;

  @override
  String toString() => 'LeaderboardTransportException(${reason.name})';
}

/// One leaderboard API request.
///
/// Desktop hosts use absolute HTTPS URIs. Web hosts pass same-origin relative
/// paths and rely on the browser origin for resolution.
class LeaderboardHttpRequest {
  const new({
    required this.method,
    required this.uri,
    this.headers = const <String, String>{},
    this.body,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List? body;
}

/// One leaderboard API response with lowercase header names.
class LeaderboardHttpResponse {
  const new({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  final int statusCode;

  /// Response headers keyed by lowercase name; repeated values are joined by
  /// comma, matching HTTP list semantics.
  final Map<String, String> headers;
  final Uint8List body;

  /// Body decoded as UTF-8, replacing malformed sequences instead of throwing.
  String get text => utf8.decode(body, allowMalformed: true);

  /// Whether the status is in the 2xx range.
  bool get isSuccess => statusCode >= 200 && statusCode < 300;
}

/// Time bounds shared by the native and web transports.
class LeaderboardHttpTimeouts {
  const new({
    this.connect = const Duration(seconds: 10),
    this.idle = const Duration(seconds: 15),
    this.overall = const Duration(seconds: 30),
  });

  /// Bound for opening the connection and receiving response headers.
  final Duration connect;

  /// Bound for each wait on response body data.
  final Duration idle;

  /// Bound for the whole request.
  final Duration overall;
}

/// Response size bound enforced before buffering the body.
class LeaderboardHttpLimits {
  const new({this.maxBodyBytes = 2 * 1024 * 1024});

  /// Maximum accepted response body size in bytes.
  final int maxBodyBytes;
}

/// Transport seam for `/api/lb/v1` requests.
abstract interface class LeaderboardHttpClient {
  /// Sends [request], translating transport errors into
  /// [LeaderboardTransportException].
  Future<LeaderboardHttpResponse> send(LeaderboardHttpRequest request);

  /// Releases any pooled connections.
  void close();
}
