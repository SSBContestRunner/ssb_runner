import 'dart:convert';

import 'package:crypto/crypto.dart';

const String updateRepository = 'SSBContestRunner/ssb_runner';
const int manifestSchemaVersion = 1;
const String defaultKeyId = 'ssb-update-2026';

final RegExp _tagPattern = RegExp(
  r'^v(\d+)\.(\d{1,2})\.(\d{1,2})(?:-(alpha|beta|rc)(\d{1,3}))?$',
);

/// One of the six fixed asset entries a release must publish.
class ReleaseAssetSpec {
  const new({
    required this.platform,
    required this.arch,
    required this.kind,
    required this.suffix,
    required this.artifactGroup,
  });

  final String platform;
  final String arch;
  final String kind;
  final String suffix;
  final String artifactGroup;
}

const List<ReleaseAssetSpec> releaseAssetSpecs = [
  ReleaseAssetSpec(
    platform: 'windows',
    arch: 'x64',
    kind: 'inno-installer',
    suffix: '-windows-setup.exe',
    artifactGroup: 'ssb-runner-windows',
  ),
  ReleaseAssetSpec(
    platform: 'windows',
    arch: 'x64',
    kind: 'portable-zip',
    suffix: '-windows.zip',
    artifactGroup: 'ssb-runner-windows',
  ),
  ReleaseAssetSpec(
    platform: 'linux',
    arch: 'x64',
    kind: 'appimage',
    suffix: '-linux.AppImage',
    artifactGroup: 'ssb-runner-linux',
  ),
  ReleaseAssetSpec(
    platform: 'linux',
    arch: 'x64',
    kind: 'deb',
    suffix: '-linux.deb',
    artifactGroup: 'ssb-runner-linux',
  ),
  ReleaseAssetSpec(
    platform: 'linux',
    arch: 'x64',
    kind: 'portable-zip',
    suffix: '-linux.zip',
    artifactGroup: 'ssb-runner-linux',
  ),
  ReleaseAssetSpec(
    platform: 'macos',
    arch: 'arm64',
    kind: 'dmg',
    suffix: '-macos-arm64.dmg',
    artifactGroup: 'ssb-runner-macos',
  ),
];

/// A validated release identity derived from the tag and `pubspec.yaml`.
class ReleaseIdentity {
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

  /// Only accepted file name for [spec] at this release.
  String assetName(ReleaseAssetSpec spec) =>
      'ssb_runner-$version+$buildNumber${spec.suffix}';
}

/// Validates the tag, pubspec version and build-number formula.
ReleaseIdentity parseReleaseIdentity({
  required String tag,
  required String pubspecVersion,
}) {
  final match = _tagPattern.firstMatch(tag);
  if (match == null) {
    throw FormatException(
      'release tag is not in the vX.Y.Z(-alphaNN) form: $tag',
    );
  }
  final major = int.parse(match.group(1)!);
  final minor = int.parse(match.group(2)!);
  final patch = int.parse(match.group(3)!);
  final kind = match.group(4);
  final serialText = match.group(5);
  final core = '$major.$minor.$patch';
  final parts = pubspecVersion.trim().split('+');
  if (parts.length != 2 || parts[0] != core) {
    throw FormatException(
      'pubspec version $pubspecVersion does not match tag $tag',
    );
  }
  final buildNumber = int.tryParse(parts[1]);
  if (buildNumber == null || buildNumber <= 0) {
    throw FormatException('pubspec build number is invalid: $pubspecVersion');
  }
  final serial = buildNumber % 1000;
  final expected = ((major * 100 + minor) * 100 + patch) * 1000 + serial;
  if (expected != buildNumber || minor > 99 || patch > 99) {
    throw FormatException(
      'build number $buildNumber does not follow MM_NN_PP_BBB for $core',
    );
  }
  if (kind != null) {
    final serial = int.parse(serialText!);
    if (serial <= 0 || serial > 999) {
      throw FormatException('prerelease number out of range: $tag');
    }
  }
  return ReleaseIdentity(
    tag: tag,
    version: core,
    buildNumber: buildNumber,
    prerelease: kind != null,
  );
}

/// Computes the compact manifest JSON bytes in the documented field order.
List<int> buildManifestBytes({
  required ReleaseIdentity identity,
  required String keyId,
  required Map<String, List<int>> assetBytes,
}) {
  final assets = <Map<String, Object?>>[];
  for (final spec in releaseAssetSpecs) {
    final name = identity.assetName(spec);
    final bytes = assetBytes[name];
    if (bytes == null) {
      throw StateError('missing asset bytes for $name');
    }
    assets.add({
      'platform': spec.platform,
      'arch': spec.arch,
      'kind': spec.kind,
      'name': name,
      'size': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
    });
  }
  final manifest = <String, Object?>{
    'schemaVersion': manifestSchemaVersion,
    'keyId': keyId,
    'repository': updateRepository,
    'tag': identity.tag,
    'version': identity.version,
    'buildNumber': identity.buildNumber,
    'prerelease': identity.prerelease,
    'assets': assets,
  };
  return utf8.encode(jsonEncode(manifest));
}
