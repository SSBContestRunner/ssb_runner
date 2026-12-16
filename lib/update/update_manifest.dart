import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/update/update_asset.dart';

/// Release identity fields shared by manifest consumers.
@immutable
class ReleaseInfo {
  const new({
    required this.tag,
    required this.version,
    required this.buildNumber,
    required this.prerelease,
  });

  final String tag;
  final String version;
  final int buildNumber;
  final bool prerelease;
}

/// Parsed, signature-verified release manifest.
class UpdateManifest {
  const new({required this.keyId, required this.release, required this.assets});

  static const int schemaVersion = 1;

  final String keyId;
  final ReleaseInfo release;
  final List<UpdateAsset> assets;

  String get tag => release.tag;
  String get version => release.version;
  int get buildNumber => release.buildNumber;
  bool get prerelease => release.prerelease;

  /// Asset for [key], or null when absent from this manifest.
  UpdateAsset? assetFor(UpdateAssetKey key) {
    for (final asset in assets) {
      if (asset.key == key) {
        return asset;
      }
    }
    return null;
  }
}
