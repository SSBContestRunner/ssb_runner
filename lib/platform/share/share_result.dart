/// Outcome of putting a PNG on the system clipboard.
enum ShareCopyStatus { copied, unsupported, failed }

/// Where a saved poster ended up.
class ShareSaveResult {
  const ShareSaveResult({required this.displayName, this.path});

  /// Path on desktop, suggested file name on the web.
  final String displayName;
  final String? path;
}
