import 'package:ssb_runner/platform/capabilities.dart';

/// How the API client authenticates and where requests are sent.
enum LeaderboardAuthMode { webCookie, nativeBearer }

/// Compile-time desktop endpoint definitions.
///
/// `String.fromEnvironment` only reliably reads `--dart-define` values when it
/// is a `const` call with a literal name, which matters for AOT release
/// builds. Keep these as top-level constants so the lookup stays `const`.
const String _envLeaderboardApiBase = String.fromEnvironment(
  'LEADERBOARD_API_BASE',
);
const String _envLeaderboardEntryBase = String.fromEnvironment(
  'LEADERBOARD_ENTRY_BASE',
);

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

  /// Like [tryForPlatform], but throws a descriptive [StateError] when the
  /// native endpoint configuration is missing or invalid.
  factory forPlatform({bool? isWeb, Uri? apiBase, Uri? entryBase}) {
    final endpoint = LeaderboardEndpoint.tryForPlatform(
      isWeb: isWeb,
      apiBase: apiBase,
      entryBase: entryBase,
    );
    if (endpoint != null) {
      return endpoint;
    }
    final api = _configuredBase(
      apiBase,
      debugApiBaseOverride,
      _envLeaderboardApiBase,
    );
    final entry = _configuredBase(
      entryBase,
      debugEntryBaseOverride,
      _envLeaderboardEntryBase,
    );
    final invalid = <String>[
      if (api == null) _apiBaseDefine,
      if (entry == null) _entryBaseDefine,
    ].join(', ');
    throw StateError(
      'leaderboard endpoint is not configured or invalid: $invalid must be an '
      'absolute http(s) URI with a host',
    );
  }

  factory _native(Uri api, Uri entry) {
    return LeaderboardEndpoint(
      apiBase: _normalizeBase(api),
      entryBase: _normalizeBase(entry),
      authMode: LeaderboardAuthMode.nativeBearer,
    );
  }

  /// Picks the configuration for the platform, or returns `null` when a
  /// desktop build has no valid endpoint configuration.
  ///
  /// Web builds always use same-origin relative paths. Native builds fail
  /// closed and never fall back to the Web origin when either base is missing
  /// or invalid.
  static LeaderboardEndpoint? tryForPlatform({
    bool? isWeb,
    Uri? apiBase,
    Uri? entryBase,
  }) {
    if (isWeb ?? PlatformCapabilities.isWeb) {
      return LeaderboardEndpoint.web();
    }
    final api = _configuredBase(
      apiBase,
      debugApiBaseOverride,
      _envLeaderboardApiBase,
    );
    final entry = _configuredBase(
      entryBase,
      debugEntryBaseOverride,
      _envLeaderboardEntryBase,
    );
    if (api == null || entry == null) {
      return null;
    }
    return LeaderboardEndpoint._native(api, entry);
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

  static Uri? _configuredBase(Uri? explicit, String? override, String env) {
    if (explicit != null) {
      return _validatedBase(explicit);
    }
    final trimmed = (override ?? env).trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) {
      return null;
    }
    return _validatedBase(parsed);
  }

  static Uri? _validatedBase(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      return null;
    }
    if (uri.host.isEmpty) {
      return null;
    }
    return uri;
  }
}
