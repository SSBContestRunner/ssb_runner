import 'package:ssb_runner/update/update_constants.dart';

/// Direct GitHub download URL for one release asset.
///
/// `Uri.encodeComponent` turns the `+` in the version into `%2B` and encodes
/// every other reserved character in the fixed file name.
Uri updateReleaseAssetUri(String tag, String assetName) {
  final path =
      '/$updateRepository/releases/download/'
      '${Uri.encodeComponent(tag)}/${Uri.encodeComponent(assetName)}';
  return Uri.https('github.com', path);
}

Uri updateManifestUri(String tag) =>
    updateReleaseAssetUri(tag, 'update-manifest.json');

Uri updateSignatureUri(String tag) =>
    updateReleaseAssetUri(tag, 'update-manifest.json.sig');

Uri updateReleasePageUri(String tag) => Uri.https(
  'github.com',
  '/$updateRepository/releases/tag/${Uri.encodeComponent(tag)}',
);

Uri updateReleasesAtomUri() =>
    Uri.https('github.com', '/$updateRepository/releases.atom');

Uri updateReleasesApiUri() => Uri.https(
  'api.github.com',
  '/repos/$updateRepository/releases',
  {'per_page': '20'},
);

Uri updateLatestReleaseApiUri() =>
    Uri.https('api.github.com', '/repos/$updateRepository/releases/latest');

/// Builds a mirror URL by prefixing the direct GitHub URL.
Uri updateMirrorUri(String prefix, Uri direct) {
  final trimmed = prefix.trim().replaceFirst(RegExp(r'/+$'), '');
  return Uri.parse('$trimmed/$direct');
}

/// Download candidates: GitHub direct first, then each configured mirror.
List<Uri> updateDownloadUrls({
  required String tag,
  required String assetName,
  List<String> mirrorPrefixes = const [],
}) {
  final direct = updateReleaseAssetUri(tag, assetName);
  return [
    direct,
    for (final prefix in mirrorPrefixes) updateMirrorUri(prefix, direct),
  ];
}

/// Validates a custom mirror prefix: an absolute HTTPS URL without query.
Uri? parseUpdateMirrorPrefix(String raw) {
  final trimmed = raw.trim().replaceFirst(RegExp(r'/+$'), '');
  if (trimmed.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    return null;
  }
  if (uri.hasQuery || uri.hasFragment) {
    return null;
  }
  return uri;
}
