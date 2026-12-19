import 'dart:io';

import 'package:args/args.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';

/// Signs an unsigned manifest JSON document with a local Ed25519 key file.
///
/// The signing key is supplied explicitly (for example the test key in
/// `fixtures/leaderboard/v1/test_signing_key.json`); production keys stay in
/// the offline signing environment and are never embedded or logged beyond
/// their keyId.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('manifest', help: 'Unsigned manifest JSON file (required).')
    ..addOption('key', help: 'Signing key JSON file (required).')
    ..addOption('out', help: 'Signed manifest output path (required).');
  final options = parser.parse(args);
  final manifestPath = options['manifest'] as String?;
  final keyPath = options['key'] as String?;
  final outPath = options['out'] as String?;
  if (manifestPath == null || keyPath == null || outPath == null) {
    stderr.writeln(
      'usage: dart run bin/sign_manifest.dart '
      '--manifest <unsigned.json> --key <key.json> --out <signed.json>',
    );
    exitCode = 64;
    return;
  }
  try {
    final unsigned = readManifestDocument(manifestPath);
    final key = await SigningKey.load(keyPath);
    final signed = await signUnsignedManifestDocument(
      unsignedManifest: unsigned,
      key: key,
    );
    writeManifestDocument(outPath, signed);
    final version = signed['manifestVersion'];
    stdout
      ..writeln('signed manifest written to $outPath')
      ..writeln('manifestVersion: $version')
      ..writeln('keyId: ${key.keyId}');
  } on Object catch (error) {
    stderr.writeln('::error::$error');
    exitCode = 1;
  }
}
