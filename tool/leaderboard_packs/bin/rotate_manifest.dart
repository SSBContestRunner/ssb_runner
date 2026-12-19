import 'dart:io';

import 'package:args/args.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';

/// Re-signs an existing manifest's pack entries into a new manifestVersion
/// without rebuilding any pack.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption(
      'manifest',
      help: 'Existing signed/unsigned manifest (required).',
    )
    ..addOption('key', help: 'New signing key JSON file (required).')
    ..addOption('manifest-version', help: 'New manifestVersion (required).')
    ..addOption(
      'min-manifest-version',
      help: 'New minManifestVersion (required).',
    )
    ..addOption('issued-at', help: 'New issuedAt in Unix ms (required).')
    ..addOption('expires-at', help: 'New expiresAt in Unix ms (required).')
    ..addOption('out', help: 'Signed manifest output path (required).');
  final options = parser.parse(args);
  final manifestPath = options['manifest'] as String?;
  final keyPath = options['key'] as String?;
  final outPath = options['out'] as String?;
  if (manifestPath == null ||
      keyPath == null ||
      outPath == null ||
      options['manifest-version'] == null ||
      options['min-manifest-version'] == null ||
      options['issued-at'] == null ||
      options['expires-at'] == null) {
    stderr.writeln(
      'usage: dart run bin/rotate_manifest.dart --manifest <manifest.json> '
      '--key <key.json> --manifest-version <n> --min-manifest-version <n> '
      '--issued-at <ms> --expires-at <ms> --out <signed.json>',
    );
    exitCode = 64;
    return;
  }
  try {
    final existing = readManifestDocument(manifestPath);
    final key = await SigningKey.load(keyPath);
    final rotated = await rotateSignedManifest(
      existingManifest: existing,
      newManifestVersion: int.parse(options['manifest-version'] as String),
      issuedAt: int.parse(options['issued-at'] as String),
      expiresAt: int.parse(options['expires-at'] as String),
      minManifestVersion: int.parse(options['min-manifest-version'] as String),
      key: key,
    );
    writeManifestDocument(outPath, rotated);
    stdout
      ..writeln('rotated manifest written to $outPath')
      ..writeln('manifestVersion: ${rotated['manifestVersion']}')
      ..writeln('entries: ${(rotated['entries']! as List<Object?>).length}')
      ..writeln('keyId: ${key.keyId}');
  } on Object catch (error) {
    stderr.writeln('::error::$error');
    exitCode = 1;
  }
}
