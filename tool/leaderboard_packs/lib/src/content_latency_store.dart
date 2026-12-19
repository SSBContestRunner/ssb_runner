import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/src/content_latency_builder.dart';

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Default absolute path of the committed content latency manifest.
String defaultContentLatencyPath(String repoRoot) =>
    p.join(repoRoot, kContentLatencyRelativePath);

/// Loads and validates the content latency manifest from [path].
ContentLatencyManifest loadContentLatencyManifestFromFile(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError(
      'Content latency manifest missing: $path. '
      'Run: dart run bin/build_content_latency_manifest.dart',
    );
  }
  final decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException(
      'Content latency manifest is not a JSON object',
    );
  }
  return ContentLatencyManifest.fromJson(decoded);
}

/// Loads the manifest bound to `contentVersion`, failing closed on mismatch.
ContentLatencyManifest loadContentLatencyManifest(
  String repoRoot, {
  String? path,
  String expectedContentVersion = kContentVersion,
}) {
  final manifest = loadContentLatencyManifestFromFile(
    path ?? defaultContentLatencyPath(repoRoot),
  );
  if (manifest.contentVersion != expectedContentVersion) {
    throw FormatException(
      'Content latency manifest contentVersion ${manifest.contentVersion} '
      'does not match expected $expectedContentVersion',
    );
  }
  return manifest;
}

/// SHA-256 of the manifest file bytes (used to freeze batch inputs).
String contentLatencyFileSha256(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();

/// Loads the manifest for [repoRoot] and returns it with its file digest.
({ContentLatencyManifest manifest, String fileSha256, String path})
loadContentLatencyFixture(String repoRoot, {String? path}) {
  final resolved = path ?? defaultContentLatencyPath(repoRoot);
  final manifest = loadContentLatencyManifest(repoRoot, path: resolved);
  final digest = contentLatencyFileSha256(resolved);
  if (!_hex64.hasMatch(digest)) {
    throw StateError('Unexpected manifest digest format: $digest');
  }
  return (manifest: manifest, fileSha256: digest, path: resolved);
}
