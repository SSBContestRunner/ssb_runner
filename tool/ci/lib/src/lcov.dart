import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

/// One `SF` record of an LCOV file: a repository-relative path plus the hit
/// count of every instrumented executable line.
class LcovRecord {
  LcovRecord(this.path, this.lines);

  final String path;
  final Map<int, int> lines;

  int get hitLines => lines.values.where((hits) => hits > 0).length;
}

/// Parsed representation of an LCOV file, normalized to repository-relative
/// POSIX paths so the same tool works for local runs (absolute host paths) and
/// CI (container paths).
class LcovFile {
  LcovFile(this.records);

  factory LcovFile.parse(String content, {required String repoRoot}) {
    final records = <LcovRecord>[];
    String? currentPath;
    var currentLines = <int, int>{};

    for (final rawLine in content.split('\n')) {
      final line = rawLine.trimRight();
      if (line.startsWith('SF:')) {
        currentPath = _normalizePath(line.substring(3), repoRoot);
        currentLines = <int, int>{};
      } else if (line.startsWith('DA:')) {
        final parts = line.substring(3).split(',');
        if (parts.length >= 2 && currentPath != null) {
          final lineNumber = int.tryParse(parts[0]);
          final hits = int.tryParse(parts[1]);
          if (lineNumber != null && hits != null) {
            currentLines[lineNumber] = hits;
          }
        }
      } else if (line == 'end_of_record') {
        if (currentPath != null) {
          records.add(LcovRecord(currentPath, currentLines));
        }
        currentPath = null;
        currentLines = <int, int>{};
      }
    }

    if (currentPath != null) {
      records.add(LcovRecord(currentPath, currentLines));
    }

    return LcovFile(records);
  }

  factory LcovFile.read(String path, {required String repoRoot}) {
    return LcovFile.parse(File(path).readAsStringSync(), repoRoot: repoRoot);
  }

  final List<LcovRecord> records;

  Map<String, LcovRecord> get byPath => {
    for (final record in records) record.path: record,
  };

  /// Keeps production `lib/` code only and drops the configured exclusions.
  LcovFile filtered({required List<String> excludePatterns}) {
    final excludes = excludePatterns.map(Glob.new).toList(growable: false);
    final kept = <LcovRecord>[
      for (final record in records)
        if (record.path.startsWith('lib/') &&
            !excludes.any((glob) => glob.matches(record.path)))
          record,
    ];
    return LcovFile(kept);
  }

  void write(String path) {
    final buffer = StringBuffer();
    for (final record in records) {
      final lines = record.lines.keys.toList()..sort();
      buffer.writeln('TN:');
      buffer.writeln('SF:${record.path}');
      for (final line in lines) {
        buffer.writeln('DA:$line,${record.lines[line]}');
      }
      buffer.writeln('LF:${record.lines.length}');
      buffer.writeln('LH:${record.hitLines}');
      buffer.writeln('end_of_record');
    }
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(buffer.toString());
  }
}

String _normalizePath(String raw, String repoRoot) {
  var value = raw.trim().replaceAll(r'\', '/');
  var root = repoRoot.replaceAll(r'\', '/');
  if (!root.endsWith('/')) {
    root = '$root/';
  }
  if (value.startsWith(root)) {
    value = value.substring(root.length);
  }
  value = value.replaceFirst(RegExp('^/+'), '');
  return p.posix.normalize(value);
}
