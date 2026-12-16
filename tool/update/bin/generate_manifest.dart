import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_update_tool/src/manifest.dart';
import 'package:ssb_update_tool/src/release.dart';

Future<void> main(List<String> args) async {
  final options = _parseArgs(args);
  final repoRoot = p.normalize(options['repo-root'] ?? Directory.current.path);
  final artifactsDir = options['artifacts-dir'];
  final releaseDir = options['release-dir'];
  if (artifactsDir == null || releaseDir == null) {
    stderr.writeln(
      'usage: dart run bin/generate_manifest.dart '
      '--repo-root <dir> --artifacts-dir <dir> --release-dir <dir>',
    );
    exit(64);
  }
  final tag = options['tag'] ?? Platform.environment['GITHUB_REF_NAME'] ?? '';
  final seed = Platform.environment['UPDATE_SIGNING_KEY'] ?? '';
  final keyId = options['key-id'] ?? defaultKeyId;
  try {
    final identity = parseReleaseIdentity(
      tag: tag,
      pubspecVersion: readPubspecVersion(repoRoot),
    );
    final staged = stageReleaseArtifacts(
      identity: identity,
      artifactsDir: artifactsDir,
      releaseDir: releaseDir,
    );
    await writeSignedManifest(
      identity: identity,
      releaseDir: releaseDir,
      keyId: keyId,
      seedBase64: seed,
    );
    stdout.writeln(
      'staged ${staged.length} packages and signed '
      '${identity.tag} ($keyId)',
    );
  } on Object catch (error) {
    stderr.writeln('::error::$error');
    exit(1);
  }
}

Map<String, String> _parseArgs(List<String> args) {
  final result = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--') || i + 1 >= args.length) {
      throw FormatException('invalid argument: $arg');
    }
    result[arg.substring(2)] = args[++i];
  }
  return result;
}
