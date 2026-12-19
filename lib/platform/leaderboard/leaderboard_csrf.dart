/// Cookie name carrying the CSRF double-submit token.
const String leaderboardCsrfCookieName = 'lb_csrf';

/// Header carrying the CSRF double-submit token on state-changing requests.
const String leaderboardCsrfHeaderName = 'X-LB-CSRF';

/// Reads [name] from a `document.cookie` or `Cookie` header string.
///
/// Returns the first non-empty value for [name], or null when the cookie is
/// absent or empty.
String? parseCsrfCookie(
  String cookieHeader, {
  String name = leaderboardCsrfCookieName,
}) {
  for (final part in cookieHeader.split(';')) {
    final separator = part.indexOf('=');
    if (separator <= 0) {
      continue;
    }
    final key = part.substring(0, separator).trim();
    if (key != name) {
      continue;
    }
    final value = part.substring(separator + 1).trim();
    if (value.isNotEmpty) {
      return value;
    }
  }
  return null;
}
