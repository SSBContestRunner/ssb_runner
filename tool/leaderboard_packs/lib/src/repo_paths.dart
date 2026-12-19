import 'dart:io';

import 'package:path/path.dart' as p;

/// Walks up from the current directory until the repository root is found.
String findRepoRoot({String? startPath}) {
  var current = Directory(startPath ?? Directory.current.path).absolute;
  while (true) {
    final hasVoice = Directory(p.join(current.path, 'assets', 'voice'))
        .existsSync();
    final hasVectors = File(
      p.join(current.path, 'fixtures', 'leaderboard', 'v1', 'vectors.json'),
    ).existsSync();
    if (hasVoice && hasVectors) {
      return current.path;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      final origin = startPath ?? Directory.current.path;
      throw StateError('Could not locate the repository root from $origin');
    }
    current = parent;
  }
}

/// Repository-relative POSIX path for [file] under [root].
String relativePosixPath(String root, String file) =>
    p.posix.joinAll(p.split(p.relative(file, from: root)));
