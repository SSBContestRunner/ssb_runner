import 'package:glob/glob.dart';

import 'config.dart';
import 'lcov.dart';

/// Covered / total executable lines for one scope.
class CoverageStats {
  const CoverageStats(this.covered, this.total);

  static const empty = CoverageStats(0, 0);

  final int covered;
  final int total;

  double get percent => total == 0 ? 100 : covered * 100 / total;

  CoverageStats operator +(CoverageStats other) =>
      CoverageStats(covered + other.covered, total + other.total);
}

/// One entry of the per-directory floor table.
class DirectoryResult {
  const DirectoryResult({
    required this.path,
    required this.minPercent,
    required this.stats,
  });

  final String path;
  final double minPercent;
  final CoverageStats stats;

  bool get passed => stats.total == 0 || stats.percent >= minPercent;
}

/// One changed file of the PR diff that has at least one executable line.
class DiffFileResult {
  const DiffFileResult({
    required this.path,
    required this.executableLines,
    required this.coveredLines,
    required this.uncoveredLines,
  });

  final String path;
  final int executableLines;
  final int coveredLines;
  final List<int> uncoveredLines;

  CoverageStats get stats => CoverageStats(coveredLines, executableLines);
}

/// Dimension 1 result: the PR's own added executable lines.
class DiffResult {
  DiffResult(this.files);

  final List<DiffFileResult> files;

  CoverageStats get stats =>
      files.fold(CoverageStats.empty, (sum, file) => sum + file.stats);

  bool get hasUncoveredLines =>
      files.any((file) => file.uncoveredLines.isNotEmpty);
}

CoverageStats overallStats(LcovFile lcov) {
  var stats = CoverageStats.empty;
  for (final record in lcov.records) {
    stats += CoverageStats(record.hitLines, record.lines.length);
  }
  return stats;
}

List<DirectoryResult> directoryResults({
  required LcovFile lcov,
  required List<DirectoryThreshold> thresholds,
}) {
  return [
    for (final threshold in thresholds)
      DirectoryResult(
        path: threshold.path,
        minPercent: threshold.minPercent,
        stats: _statsUnder(lcov, threshold.path),
      ),
  ];
}

CoverageStats _statsUnder(LcovFile lcov, String directory) {
  final prefix = directory.endsWith('/') ? directory : '$directory/';
  var stats = CoverageStats.empty;
  for (final record in lcov.records) {
    if (record.path.startsWith(prefix)) {
      stats += CoverageStats(record.hitLines, record.lines.length);
    }
  }
  return stats;
}

/// Intersects the PR's added lines with the filtered LCOV records. Lines that
/// are not instrumented (comments, blanks, excluded files) never enter the
/// denominator.
DiffResult diffCoverage({
  required Map<String, Set<int>> addedLines,
  required LcovFile filteredLcov,
  required List<Glob> excludes,
}) {
  final records = filteredLcov.byPath;
  final results = <DiffFileResult>[];

  addedLines.forEach((path, lines) {
    if (!path.startsWith('lib/')) {
      return;
    }
    if (excludes.any((glob) => glob.matches(path))) {
      return;
    }
    final record = records[path];
    if (record == null) {
      return;
    }

    final executable = <int>[];
    final uncovered = <int>[];
    for (final line in lines.toList()..sort()) {
      final hits = record.lines[line];
      if (hits == null) {
        continue;
      }
      executable.add(line);
      if (hits == 0) {
        uncovered.add(line);
      }
    }

    if (executable.isEmpty) {
      return;
    }

    results.add(
      DiffFileResult(
        path: path,
        executableLines: executable.length,
        coveredLines: executable.length - uncovered.length,
        uncoveredLines: uncovered,
      ),
    );
  });

  results.sort((a, b) => a.path.compareTo(b.path));
  return DiffResult(results);
}
