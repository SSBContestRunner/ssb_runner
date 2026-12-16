import 'package:flutter/foundation.dart' show immutable;

enum UpdatePlatform {
  windows('windows'),
  linux('linux'),
  macos('macos');

  new(this.id);

  final String id;

  static UpdatePlatform? parse(String raw) {
    for (final value in values) {
      if (value.id == raw) {
        return value;
      }
    }
    return null;
  }
}

enum UpdateArch {
  x64('x64'),
  universal('universal');

  new(this.id);

  final String id;

  static UpdateArch? parse(String raw) {
    for (final value in values) {
      if (value.id == raw) {
        return value;
      }
    }
    return null;
  }
}

enum UpdateAssetKind {
  innoInstaller('inno-installer'),
  portableZip('portable-zip'),
  appImage('appimage'),
  deb('deb'),
  dmg('dmg');

  new(this.id);

  final String id;

  static UpdateAssetKind? parse(String raw) {
    for (final value in values) {
      if (value.id == raw) {
        return value;
      }
    }
    return null;
  }
}

/// Unique key of one release asset entry.
@immutable
class UpdateAssetKey {
  const new({required this.platform, required this.arch, required this.kind});

  final UpdatePlatform platform;
  final UpdateArch arch;
  final UpdateAssetKind kind;

  @override
  bool operator ==(Object other) =>
      other is UpdateAssetKey &&
      other.platform == platform &&
      other.arch == arch &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(platform, arch, kind);

  @override
  String toString() => '${platform.id}/${arch.id}/${kind.id}';
}

/// Fixed suffix of one of the six assets every release must publish.
class UpdateAssetRule {
  const new(this.key, this.suffix);

  final UpdateAssetKey key;
  final String suffix;
}

/// The six accepted asset entries, in the canonical manifest order.
const List<UpdateAssetRule> updateAssetRules = [
  UpdateAssetRule(
    UpdateAssetKey(
      platform: UpdatePlatform.windows,
      arch: UpdateArch.x64,
      kind: UpdateAssetKind.innoInstaller,
    ),
    '-windows-setup.exe',
  ),
  UpdateAssetRule(
    UpdateAssetKey(
      platform: UpdatePlatform.windows,
      arch: UpdateArch.x64,
      kind: UpdateAssetKind.portableZip,
    ),
    '-windows.zip',
  ),
  UpdateAssetRule(
    UpdateAssetKey(
      platform: UpdatePlatform.linux,
      arch: UpdateArch.x64,
      kind: UpdateAssetKind.appImage,
    ),
    '-linux.AppImage',
  ),
  UpdateAssetRule(
    UpdateAssetKey(
      platform: UpdatePlatform.linux,
      arch: UpdateArch.x64,
      kind: UpdateAssetKind.deb,
    ),
    '-linux.deb',
  ),
  UpdateAssetRule(
    UpdateAssetKey(
      platform: UpdatePlatform.linux,
      arch: UpdateArch.x64,
      kind: UpdateAssetKind.portableZip,
    ),
    '-linux.zip',
  ),
  UpdateAssetRule(
    UpdateAssetKey(
      platform: UpdatePlatform.macos,
      arch: UpdateArch.universal,
      kind: UpdateAssetKind.dmg,
    ),
    '-macos.dmg',
  ),
];

/// Looks up the fixed naming rule for [key], or null for an unknown key.
UpdateAssetRule? updateAssetRuleFor(UpdateAssetKey key) {
  for (final rule in updateAssetRules) {
    if (rule.key == key) {
      return rule;
    }
  }
  return null;
}

/// Builds the only accepted file name for [key].
String expectedAssetName({
  required String version,
  required int buildNumber,
  required UpdateAssetKey key,
}) {
  final rule = updateAssetRuleFor(key);
  if (rule == null) {
    throw ArgumentError.value(key, 'key', 'unknown update asset key');
  }
  return 'ssb_runner-$version+$buildNumber${rule.suffix}';
}

/// Stable string id of [key] used in cache names and runtime records.
String updateAssetKeyId(UpdateAssetKey key) =>
    '${key.platform.id}-${key.arch.id}-${key.kind.id}';

/// One verified asset entry from the signed manifest.
class UpdateAsset {
  const new({
    required this.key,
    required this.name,
    required this.size,
    required this.sha256,
  });

  final UpdateAssetKey key;
  final String name;
  final int size;
  final String sha256;
}
