import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';

/// Verifies a signed manifest against a trust configuration using the
/// fail-closed loader. Exits non-zero unless the manifest is trusted for
/// existing tickets.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('manifest', help: 'Signed manifest JSON file (required).')
    ..addOption('trust', help: 'Trust config JSON file (required).')
    ..addOption('now', help: 'Optional server time in Unix milliseconds.')
    ..addFlag('require-new-issuance', negatable: false);
  final options = parser.parse(args);
  final manifestPath = options['manifest'] as String?;
  final trustPath = options['trust'] as String?;
  if (manifestPath == null || trustPath == null) {
    stderr.writeln(
      'usage: dart run bin/verify_manifest.dart '
      '--manifest <signed.json> --trust <trust.json> [--now <ms>]',
    );
    exitCode = 64;
    return;
  }
  try {
    final manifest = readManifestDocument(manifestPath);
    final trust = loadTrustConfigFailClosed(trustPath);
    final nowText = options['now'] as String?;
    final decision = await verifyManifestWithTrust(
      manifest: manifest,
      trustConfig: trust,
      now: nowText == null ? null : int.parse(nowText),
    );
    const encoder = JsonEncoder.withIndent('  ');
    stdout.writeln(encoder.convert(decision.toJson()));
    final requireNew = options['require-new-issuance'] as bool;
    final trusted = requireNew
        ? decision.trustedForNewIssuance
        : decision.trustedForExisting;
    if (!trusted) {
      exitCode = 1;
    }
  } on Object catch (error) {
    stderr.writeln('::error::$error');
    exitCode = 1;
  }
}
