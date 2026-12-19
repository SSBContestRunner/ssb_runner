import 'package:ssb_runner/platform/capabilities.dart';

/// How the API client authenticates and where requests are sent.
enum LeaderboardAuthMode { webCookie, nativeBearer }

/// Endpoint configuration for the leaderboard API.
///
/// Web builds use same-origin relative paths under `/api/lb/v1/`; the browser
/// transport attaches the HttpOnly cookie and CSRF header. Desktop builds use
/// configured absolute bases: authenticated calls go to [apiBase] with a
/// bearer token, while credential-less registration and recovery go to
/// [entryBase], a host the Web origin cannot read.
class LeaderboardEndpoint {
  const new({
    required this.apiBase,
    required this.entryBase,
    required this.authMode,
  });

  /// Same-origin browser configuration.
  factory web() => LeaderboardEndpoint(
    apiBase: Uri(path: kLeaderboardApiBasePath),
    entryBase: Uri(path: kLeaderboardApiBasePath),
    authMode: LeaderboardAuthMode.webCookie,
  );

  /// Picks the configuration for the platform; [isWeb] exists for tests.
  factory forPlatform({bool? isWeb, Uri? apiBase, Uri? entryBase}) {
    if (isWeb ?? PlatformCapabilities.isWeb) {
      return LeaderboardEndpoint.web();
    }
    final api =
        apiBase ?? _configuredBase(_apiBaseDefine, debugApiBaseOverride);
    final entry =
        entryBase ?? _configuredBase(_entryBaseDefine, debugEntryBaseOverride);
    return LeaderboardEndpoint(
      apiBase: _normalizeBase(api),
      entryBase: _normalizeBase(entry),
      authMode: LeaderboardAuthMode.nativeBearer,
    );
  }

  /// Relative base path shared by every Protocol v1 endpoint.
  static const String kLeaderboardApiBasePath = '/api/lb/v1/';

  static const String _apiBaseDefine = 'LEADERBOARD_API_BASE';
  static const String _entryBaseDefine = 'LEADERBOARD_ENTRY_BASE';

  /// Test hook overriding the compile-time API base define.
  static String? debugApiBaseOverride;

  /// Test hook overriding the compile-time entry base define.
  static String? debugEntryBaseOverride;

  final Uri apiBase;
  final Uri entryBase;
  final LeaderboardAuthMode authMode;

  /// Whether session cookies (not bearer headers) carry the identity.
  bool get usesCookies => authMode == LeaderboardAuthMode.webCookie;

  /// Resolves [path] (without a leading slash) against [apiBase].
  Uri resolveApi(String path, [Map<String, String>? query]) =>
      _resolve(apiBase, path, query);

  /// Resolves [path] against [entryBase].
  Uri resolveEntry(String path, [Map<String, String>? query]) =>
      _resolve(entryBase, path, query);

  static Uri _resolve(Uri base, String path, Map<String, String>? query) {
    final normalized = base.path.endsWith('/')
        ? base
        : base.replace(path: '${base.path}/');
    final uri = normalized.resolve(path);
    if (query == null || query.isEmpty) {
      return uri;
    }
    return uri.replace(queryParameters: query);
  }

  static Uri _normalizeBase(Uri base) {
    if (base.path.endsWith('/')) {
      return base;
    }
    return base.replace(path: '${base.path}/');
  }

  static Uri _configuredBase(String define, String? override) {
    final raw = override ?? String.fromEnvironment(define);
    if (raw.isEmpty) {
      throw StateError(
        'leaderboard endpoint is not configured: pass a base URI or define '
        '$define',
      );
    }
    return Uri.parse(raw);
  }
}
