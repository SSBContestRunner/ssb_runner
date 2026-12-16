import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_update_tool/src/manifest.dart';
import 'package:yaml/yaml.dart';

/// Signs [manifestBytes] with the Ed25519 seed and writes the signature file.
Future<List<int>> signManifestBytes({
  required List<int> manifestBytes,
  required String seedBase64,
}) async {
  final seed = _decodeSeed(seedBase64);
  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPairFromSeed(seed);
  final signature = await algorithm.sign(manifestBytes, keyPair: keyPair);
  final publicKey = await keyPair.extractPublicKey();
  final valid = await algorithm.verify(
    manifestBytes,
    signature: Signature(signature.bytes, publicKey: publicKey),
  );
  if (!valid) {
    throw StateError('manifest self-verification failed');
  }
  return signature.bytes;
}

Uint8List _decodeSeed(String seedBase64) {
  final List<int> decoded;
  try {
    decoded = base64Decode(seedBase64.trim());
  } on FormatException {
    throw const FormatException('UPDATE_SIGNING_KEY is not valid Base64');
  }
  if (decoded.length != 32) {
    throw const FormatException(
      'UPDATE_SIGNING_KEY must decode to a 32-byte Ed25519 seed',
    );
  }
  return Uint8List.fromList(decoded);
}

/// Reads the version line from `pubspec.yaml`.
String readPubspecVersion(String repoRoot) {
  final file = File(p.join(repoRoot, 'pubspec.yaml'));
  if (!file.existsSync()) {
    throw StateError('pubspec.yaml not found under $repoRoot');
  }
  final Object? yaml = loadYaml(file.readAsStringSync());
  if (yaml is! YamlMap) {
    throw StateError('pubspec.yaml is not a YAML map');
  }
  final version = yaml['version'];
  if (version is! String || version.isEmpty) {
    throw StateError('pubspec.yaml has no version');
  }
  return version;
}

/// Validates the three platform artifact folders and stages the six packages.
List<String> stageReleaseArtifacts({
  required ReleaseIdentity identity,
  required String artifactsDir,
  required String releaseDir,
}) {
  final expectedByGroup = <String, List<String>>{};
  for (final spec in releaseAssetSpecs) {
    expectedByGroup
        .putIfAbsent(spec.artifactGroup, () => [])
        .add(identity.assetName(spec));
  }
  final release = Directory(releaseDir);
  if (release.existsSync() && release.listSync().isNotEmpty) {
    throw StateError('release directory is not empty: $releaseDir');
  }
  release.createSync(recursive: true);
  final staged = <String>[];
  final seen = <String>{};
  for (final entry in expectedByGroup.entries) {
    final sourceDir = Directory(p.join(artifactsDir, entry.key));
    if (!sourceDir.existsSync() ||
        FileSystemEntity.isLinkSync(sourceDir.path)) {
      throw StateError('missing artifact directory: ${entry.key}');
    }
    final expected = entry.value.toSet();
    final names =
        sourceDir.listSync().map((entity) => p.basename(entity.path)).toList()
          ..sort();
    for (final name in names) {
      if (!expected.contains(name)) {
        throw StateError('unexpected artifact in ${entry.key}: $name');
      }
      final source = p.join(sourceDir.path, name);
      if (FileSystemEntity.isLinkSync(source)) {
        throw StateError('artifact must not be a link: $name');
      }
      if (!File(source).existsSync()) {
        throw StateError('artifact is not a regular file: $name');
      }
      if (!seen.add(name)) {
        throw StateError('duplicate artifact: $name');
      }
      final bytes = File(source).readAsBytesSync();
      File(p.join(releaseDir, name)).writeAsBytesSync(bytes, flush: true);
      staged.add(name);
    }
    for (final missing in expected.difference(seen)) {
      throw StateError('missing artifact: $missing');
    }
  }
  return staged;
}

/// Reads and validates the six staged assets, then signs and writes the
/// manifest and signature files into [releaseDir].
Future<void> writeSignedManifest({
  required ReleaseIdentity identity,
  required String releaseDir,
  required String keyId,
  required String seedBase64,
}) async {
  final expected = {
    for (final spec in releaseAssetSpecs) identity.assetName(spec),
  };
  final files = Directory(releaseDir)
      .listSync()
      .map((entity) => p.basename(entity.path))
      .toSet();
  final extras = files.difference(expected);
  if (extras.isNotEmpty) {
    throw StateError('unexpected files in release directory: $extras');
  }
  if (!expected.every(files.contains)) {
    throw StateError(
      'release directory is missing: ${expected.difference(files)}',
    );
  }
  final assetBytes = <String, List<int>>{
    for (final name in expected)
      name: File(p.join(releaseDir, name)).readAsBytesSync(),
  };
  final manifestBytes = buildManifestBytes(
    identity: identity,
    keyId: keyId,
    assetBytes: assetBytes,
  );
  final signature = await signManifestBytes(
    manifestBytes: manifestBytes,
    seedBase64: seedBase64,
  );
  File(p.join(releaseDir, 'update-manifest.json'))
      .writeAsBytesSync(manifestBytes, flush: true);
  File(p.join(releaseDir, 'update-manifest.json.sig'))
      .writeAsStringSync('${base64Encode(signature)}\n', flush: true);
}
