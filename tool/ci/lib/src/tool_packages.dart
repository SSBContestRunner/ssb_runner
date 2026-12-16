import 'dart:io';

import 'package:path/path.dart' as p;

/// Discovers every independent Dart package under `tool/**/pubspec.yaml`.
///
/// Packages are returned as repository-relative POSIX directories, sorted.
/// `.dart_tool/` and `build/` are generated trees and never package roots.
List<String> discoverToolPackages(String repoRoot) {
  final root = Directory(p.join(repoRoot, 'tool'));
  if (!root.existsSync()) {
    return const <String>[];
  }
  final packages = <String>[];
  for (final entity in root.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || p.basename(entity.path) != 'pubspec.yaml') {
      continue;
    }
    final relative = p.posix.joinAll(
      p.split(p.relative(entity.path, from: repoRoot)),
    );
    final segments = relative.split('/');
    if (segments.contains('.dart_tool') || segments.contains('build')) {
      continue;
    }
    packages.add(p.posix.dirname(relative));
  }
  packages.sort();
  return packages;
}
