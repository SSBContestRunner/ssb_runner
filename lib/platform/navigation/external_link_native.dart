/// Opens [url] in a new browser tab when running on the web.
///
/// Desktop builds do not expose browser channel links, so this is a no-op.
bool openExternalUrl(Uri url) => false;

/// Navigates the current browser tab to [url] when running on the web.
bool navigateToUrl(Uri url) => false;
