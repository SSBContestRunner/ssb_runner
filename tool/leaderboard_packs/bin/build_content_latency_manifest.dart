import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';

/// Regenerates the compact clip-based content latency manifest from
/// `assets/voice/**` MP3 bytes.
///
/// Usage (from `tool/leaderboard_packs`):
/// `dart run bin/build_content_latency_manifest.dart [--out <path>]`
void main(List<String> args) {
  final parser = ArgParser()
    ..addOption(
      'out',
      help: 'Output path (defaults to the committed fixture path).',
    )
    ..addOption('repo-root', help: 'Repository root override.');
  final options = parser.parse(args);
  if (options.rest.isNotEmpty) {
    stderr.writeln('Unexpected arguments: ${options.rest.join(' ')}');
    exitCode = 64;
    return;
  }
  final repoRoot = options['repo-root'] as String? ?? findRepoRoot();
  final outputPath =
      options['out'] as String? ??
      p.join(repoRoot, kContentLatencyRelativePath);
  final stopwatch = Stopwatch()..start();
  final manifest = buildContentLatencyManifest(repoRoot);
  final file = writeContentLatencyManifest(manifest, outputPath);
  final reloaded = loadContentLatencyManifest(
    repoRoot,
    path: file.path,
    expectedContentVersion: manifest.contentVersion,
  );
  if (reloaded.segments.length != manifest.segments.length) {
    stderr.writeln('Generated manifest failed reload verification');
    exitCode = 1;
    return;
  }
  stdout
    ..writeln('wrote ${file.path}')
    ..writeln('contentVersion: ${manifest.contentVersion}')
    ..writeln('segments: ${manifest.segments.length}')
    ..writeln('sourceAssets digest: ${manifest.sourceAssets.digest}')
    ..writeln('file sha256: ${contentLatencyFileSha256(file.path)}')
    ..writeln('elapsedMs: ${stopwatch.elapsedMilliseconds}');
}
