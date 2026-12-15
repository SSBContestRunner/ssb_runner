import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

/// One `BRDA` record: a branch of one conditional statement.
class LcovBranch {
  new({
    required this.line,
    required this.block,
    required this.branch,
    required this.taken,
  });

  final int line;
  final int block;
  final int branch;

  /// `null` for an LCOV `-` (never evaluated) which counts as a miss.
  final int? taken;

  bool get hit => (taken ?? 0) > 0;
}

/// One `SF` record of an LCOV file: a repository-relative path plus the hit
/// count of every instrumented executable line and branch.
class LcovRecord {
  new(this.path, this.lines, this.branches);

  final String path;
  final Map<int, int> lines;
  final List<LcovBranch> branches;

  int get hitLines => lines.values.where((hits) => hits > 0).length;

  int get totalBranches => branches.length;

  int get hitBranches => branches.where((branch) => branch.hit).length;
}

/// Parsed representation of an LCOV file, normalized to repository-relative
/// POSIX paths so the same tool works for local runs (absolute host paths) and
/// CI (container paths). Branch records are preserved end to end because the
/// strict gate enforces branch coverage.
class LcovFile {
  new(this.records);

  factory parse(String content, {required String repoRoot}) {
    final records = <LcovRecord>[];
    String? currentPath;
    var currentLines = <int, int>{};
    var currentBranches = <LcovBranch>[];

    for (final rawLine in content.split('\n')) {
      final line = rawLine.trimRight();
      if (line.startsWith('SF:')) {
        currentPath = _normalizePath(line.substring(3), repoRoot);
        currentLines = <int, int>{};
        currentBranches = <LcovBranch>[];
      } else if (line.startsWith('DA:')) {
        final parts = line.substring(3).split(',');
        if (parts.length >= 2 && currentPath != null) {
          final lineNumber = int.tryParse(parts[0]);
          final hits = int.tryParse(parts[1]);
          if (lineNumber != null && hits != null) {
            currentLines[lineNumber] = hits;
          }
        }
      } else if (line.startsWith('BRDA:')) {
        final parts = line.substring(5).split(',');
        if (parts.length >= 4 && currentPath != null) {
          final lineNumber = int.tryParse(parts[0]);
          final block = int.tryParse(parts[1]);
          final branch = int.tryParse(parts[2]);
          if (lineNumber != null && block != null && branch != null) {
            final rawTaken = parts[3];
            currentBranches.add(
              LcovBranch(
                line: lineNumber,
                block: block,
                branch: branch,
                taken: rawTaken == '-' ? null : int.tryParse(rawTaken),
              ),
            );
          }
        }
      } else if (line == 'end_of_record') {
        if (currentPath != null) {
          records.add(LcovRecord(currentPath, currentLines, currentBranches));
        }
        currentPath = null;
        currentLines = <int, int>{};
        currentBranches = <LcovBranch>[];
      }
    }

    if (currentPath != null) {
      records.add(LcovRecord(currentPath, currentLines, currentBranches));
    }

    return LcovFile(records);
  }

  factory read(String path, {required String repoRoot}) {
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
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(serialize());
  }

  /// Encodes this LCOV file in the canonical format used by [write].
  String serialize() {
    final buffer = StringBuffer();
    for (final record in records) {
      final lines = record.lines.keys.toList()..sort();
      buffer
        ..writeln('TN:')
        ..writeln('SF:${record.path}');
      for (final line in lines) {
        buffer.writeln('DA:$line,${record.lines[line]}');
      }
      for (final branch in record.branches) {
        final taken = branch.taken == null ? '-' : '${branch.taken}';
        buffer.writeln(
          'BRDA:${branch.line},${branch.block},${branch.branch},$taken',
        );
      }
      buffer
        ..writeln('LF:${record.lines.length}')
        ..writeln('LH:${record.hitLines}')
        ..writeln('BRF:${record.totalBranches}')
        ..writeln('BRH:${record.hitBranches}')
        ..writeln('end_of_record');
    }
    return buffer.toString();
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
