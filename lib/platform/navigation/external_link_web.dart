import 'package:web/web.dart' as web;

bool _isSafeHttpUrl(Uri url) =>
    (url.scheme == 'https' || url.scheme == 'http') && url.host.isNotEmpty;

/// Opens [url] in a new tab with `noopener,noreferrer` so the current
/// cross-origin isolated session stays intact.
bool openExternalUrl(Uri url) {
  if (!_isSafeHttpUrl(url)) {
    return false;
  }
  web.window.open(url.toString(), '_blank', 'noopener,noreferrer');
  return true;
}

/// Navigates the current browser tab to [url].
bool navigateToUrl(Uri url) {
  if (!_isSafeHttpUrl(url)) {
    return false;
  }
  web.window.location.assign(url.toString());
  return true;
}
