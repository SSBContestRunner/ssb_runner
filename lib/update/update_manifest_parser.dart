import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:ssb_runner/update/strict_json.dart';
import 'package:ssb_runner/update/trusted_keys.dart';
import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_constants.dart';
import 'package:ssb_runner/update/update_manifest.dart';
import 'package:ssb_runner/update/update_version.dart';

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

const Set<String> _manifestKeys = {
  'schemaVersion',
  'keyId',
  'repository',
  'tag',
  'version',
  'buildNumber',
  'prerelease',
  'assets',
};

const Set<String> _assetKeys = {
  'platform',
  'arch',
  'kind',
  'name',
  'size',
  'sha256',
};

/// Parses [bytes] into a manifest, rejecting duplicate fields, unknown keys,
/// malformed values, channel contradictions and unexpected asset names.
UpdateManifest parseUpdateManifest(List<int> bytes) {
  final decoded = parseStrictJsonBytes(bytes);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('manifest must be a JSON object');
  }
  _expectExactKeys(decoded, _manifestKeys);
  final schemaVersion = decoded['schemaVersion'];
  if (schemaVersion is! int || schemaVersion != UpdateManifest.schemaVersion) {
    throw const FormatException('unsupported schemaVersion');
  }
  if (decoded['repository'] != updateRepository) {
    throw const FormatException('unexpected repository');
  }
  final keyId = _requireString(decoded['keyId'], 'keyId');
  if (keyId.isEmpty) {
    throw const FormatException('empty keyId');
  }
  final tag = _requireString(decoded['tag'], 'tag');
  final parsedTag = parseReleaseTag(tag);
  if (parsedTag == null) {
    throw const FormatException('invalid tag');
  }
  final version = _requireString(decoded['version'], 'version');
  if (version != parsedTag.core) {
    throw const FormatException('version does not match tag');
  }
  final buildNumber = _requireInt(decoded['buildNumber'], 'buildNumber');
  if (!parsedTag.isValidBuildNumber(buildNumber)) {
    throw const FormatException('invalid buildNumber');
  }
  final prerelease = _requireBool(decoded['prerelease'], 'prerelease');
  if (prerelease != parsedTag.isPrerelease) {
    throw const FormatException('prerelease flag contradicts tag');
  }
  final assets = _parseAssets(decoded['assets'], version, buildNumber);
  return UpdateManifest(
    keyId: keyId,
    release: ReleaseInfo(
      tag: tag,
      version: version,
      buildNumber: buildNumber,
      prerelease: prerelease,
    ),
    assets: List.unmodifiable(assets),
  );
}

List<UpdateAsset> _parseAssets(Object? raw, String version, int buildNumber) {
  if (raw is! List<Object?> || raw.length != updateAssetRules.length) {
    throw const FormatException('assets must list exactly six entries');
  }
  final assets = <UpdateAsset>[];
  final seen = <UpdateAssetKey>{};
  for (final entry in raw) {
    final asset = _parseAsset(entry, version, buildNumber);
    if (!seen.add(asset.key)) {
      throw const FormatException('duplicate asset key');
    }
    assets.add(asset);
  }
  return assets;
}

UpdateAsset _parseAsset(Object? raw, String version, int buildNumber) {
  if (raw is! Map<String, Object?>) {
    throw const FormatException('asset must be an object');
  }
  _expectExactKeys(raw, _assetKeys);
  final platform = UpdatePlatform.parse(
    _requireString(raw['platform'], 'platform'),
  );
  final arch = UpdateArch.parse(_requireString(raw['arch'], 'arch'));
  final kind = UpdateAssetKind.parse(_requireString(raw['kind'], 'kind'));
  if (platform == null || arch == null || kind == null) {
    throw const FormatException('unknown asset key');
  }
  final key = UpdateAssetKey(platform: platform, arch: arch, kind: kind);
  final rule = _ruleFor(key);
  if (rule == null) {
    throw const FormatException('unsupported asset key');
  }
  final name = _requireString(raw['name'], 'name');
  final expected = expectedAssetName(
    version: version,
    buildNumber: buildNumber,
    key: key,
  );
  if (name != expected) {
    throw const FormatException('asset name does not match its key');
  }
  final size = _requireInt(raw['size'], 'size');
  if (size <= 0) {
    throw const FormatException('asset size must be positive');
  }
  final sha256 = _requireString(raw['sha256'], 'sha256');
  if (!_sha256Pattern.hasMatch(sha256)) {
    throw const FormatException('asset sha256 is malformed');
  }
  return UpdateAsset(key: key, name: name, size: size, sha256: sha256);
}

UpdateAssetRule? _ruleFor(UpdateAssetKey key) => updateAssetRuleFor(key);

void _expectExactKeys(Map<String, Object?> map, Set<String> keys) {
  if (map.length != keys.length || !map.keys.every(keys.contains)) {
    throw const FormatException('unexpected or missing fields');
  }
}

String _requireString(Object? value, String field) {
  if (value is! String) {
    throw FormatException('$field must be a string');
  }
  return value;
}

int _requireInt(Object? value, String field) {
  if (value is! int) {
    throw FormatException('$field must be an integer');
  }
  return value;
}

bool _requireBool(Object? value, String field) {
  if (value is! bool) {
    throw FormatException('$field must be a boolean');
  }
  return value;
}

/// Verifies the detached Ed25519 signature over the raw manifest bytes.
///
/// The signature file is standard Base64 (optionally surrounded by
/// whitespace). Every trusted key is tried; the matching key's id must equal
/// [expectedKeyId].
Future<bool> verifyUpdateManifestSignature({
  required List<int> manifestBytes,
  required List<int> signatureBytes,
  required String expectedKeyId,
  required Iterable<TrustedUpdateKey> trustedKeys,
}) async {
  final signature = decodeUpdateSignatureFile(signatureBytes);
  if (signature == null) {
    return false;
  }
  for (final key in trustedKeys) {
    final publicKey = _decodePublicKey(key.publicKeyBase64);
    if (publicKey == null) {
      continue;
    }
    if (await _verify(manifestBytes, signature, publicKey)) {
      return key.keyId == expectedKeyId;
    }
  }
  return false;
}

/// Decodes a detached signature file into its raw 64-byte Ed25519 signature.
List<int>? decodeUpdateSignatureFile(List<int> bytes) {
  final String text;
  try {
    text = ascii.decode(bytes).trim();
  } on FormatException {
    return null;
  }
  if (text.isEmpty || text.length > updateMaxSignatureBytes) {
    return null;
  }
  try {
    final decoded = base64Decode(text);
    return decoded.length == 64 ? decoded : null;
  } on FormatException {
    return null;
  }
}

List<int>? _decodePublicKey(String base64Key) {
  if (base64Key.isEmpty) {
    return null;
  }
  try {
    final decoded = base64Decode(base64Key);
    return decoded.length == 32 ? decoded : null;
  } on FormatException {
    return null;
  }
}

Future<bool> _verify(
  List<int> message,
  List<int> signature,
  List<int> publicKey,
) async {
  try {
    return await Ed25519().verify(
      message,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
  } on Object {
    return false;
  }
}
