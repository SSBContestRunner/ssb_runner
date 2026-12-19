/// Whether [uri] may be contacted by the leaderboard transport.
///
/// HTTPS is required for every host. Plain HTTP is accepted only for loopback
/// hosts so local development servers and VM tests work without weakening
/// production traffic.
bool isAllowedLeaderboardUri(Uri uri) {
  if (uri.host.isEmpty) {
    return false;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'https') {
    return true;
  }
  if (scheme != 'http') {
    return false;
  }
  return _isLoopbackHost(uri.host);
}

bool _isLoopbackHost(String host) {
  final normalized = host.toLowerCase();
  return normalized == 'localhost' ||
      normalized == '127.0.0.1' ||
      normalized == '::1';
}
