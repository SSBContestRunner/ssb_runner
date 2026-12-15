import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/lcov.dart';
import 'package:ssb_ci/src/metrics.dart';

/// Everything the summary, PR comment and annotations are rendered from.
class CoverageReport {
  new({
    required this.thresholds,
    required this.overall,
    required this.branch,
    required this.directories,
    required this.diff,
    required this.newFiles,
    required this.misses,
  });

  final CoverageThresholds thresholds;
  final CoverageStats overall;
  final BranchStats branch;
  final List<DirectoryResult> directories;

  /// Null when the run has no PR base to diff against (push / merge_group).
  final DiffResult? diff;

  /// Null when the run has no PR base to compute added files.
  final NewFilesResult? newFiles;

  /// Thresholds that are currently not met. In `report_only` mode these are
  /// displayed but never change the exit code.
  final List<String> misses;

  bool get diffGateApplicable =>
      diff != null && diff!.stats.total >= thresholds.diff.minChangedLines;

  bool get diffGatePassed =>
      !diffGateApplicable || diff!.stats.percent >= thresholds.diff.minPercent;

  bool get branchGateConfigured => thresholds.branch.minPercent > 0;

  bool get branchGatePassed =>
      !branchGateConfigured || branch.percent >= thresholds.branch.minPercent;

  bool get newFilesGateConfigured => thresholds.newFiles.minPercent > 0;

  bool get newFilesGatePassed {
    if (!newFilesGateConfigured) {
      return true;
    }
    final result = newFiles;
    if (result == null) {
      return true;
    }
    return result.missing.isEmpty &&
        !result.hasUncoveredLines &&
        (result.stats.total == 0 ||
            result.stats.percent >= thresholds.newFiles.minPercent);
  }

  bool get overallGateConfigured => thresholds.total.minPercent > 0;

  bool get overallGatePassed =>
      !overallGateConfigured || overall.percent >= thresholds.total.minPercent;
}

CoverageReport buildReport({
  required CoverageThresholds thresholds,
  required LcovFile filteredLcov,
  required DiffResult? diff,
  NewFilesResult? newFiles,
}) {
  final overall = overallStats(filteredLcov);
  final branch = overallBranchStats(filteredLcov);
  final directories = directoryResults(
    lcov: filteredLcov,
    thresholds: thresholds.directories,
  );
  final misses = <String>[];

  if (diff != null &&
      diff.stats.total >= thresholds.diff.minChangedLines &&
      diff.stats.percent < thresholds.diff.minPercent) {
    misses.add(
      'PR diff coverage ${_percent(diff.stats)} is below '
      '${_threshold(thresholds.diff.minPercent)}',
    );
  }

  if (thresholds.branch.minPercent > 0 &&
      branch.total > 0 &&
      branch.percent < thresholds.branch.minPercent) {
    misses.add(
      'Branch coverage ${_branchPercent(branch)} is below '
      '${_threshold(thresholds.branch.minPercent)}',
    );
  }

  if (newFiles != null && thresholds.newFiles.minPercent > 0) {
    if (newFiles.missing.isNotEmpty) {
      misses.add(
        '${newFiles.missing.length} added file(s) are not instrumented: '
        '${newFiles.missing.join(', ')}',
      );
    }
    if (newFiles.stats.total > 0 &&
        newFiles.stats.percent < thresholds.newFiles.minPercent) {
      misses.add(
        'New-file coverage ${_percent(newFiles.stats)} is below '
        '${_threshold(thresholds.newFiles.minPercent)}',
      );
    }
  }

  for (final directory in directories) {
    if (directory.stats.total > 0 && !directory.passed) {
      misses.add(
        '`${directory.path}` coverage ${_percent(directory.stats)} is below '
        '${_threshold(directory.minPercent)}',
      );
    }
  }

  if (thresholds.total.minPercent > 0 &&
      overall.percent < thresholds.total.minPercent) {
    misses.add(
      'Total coverage ${_percent(overall)} is below '
      '${_threshold(thresholds.total.minPercent)}',
    );
  }

  return CoverageReport(
    thresholds: thresholds,
    overall: overall,
    branch: branch,
    directories: directories,
    diff: diff,
    newFiles: newFiles,
    misses: misses,
  );
}

/// Markdown shared by `$GITHUB_STEP_SUMMARY` and the sticky PR comment.
String buildSummaryMarkdown(
  CoverageReport report, {
  String? runUrl,
  String? commitSha,
}) {
  final buffer = StringBuffer()
    ..writeln('<!-- ssb-runner-coverage-report -->')
    ..writeln('## Test coverage')
    ..writeln();
  if (commitSha != null && commitSha.isNotEmpty) {
    buffer
      ..writeln('**Commit:** `$commitSha`')
      ..writeln();
  }

  if (report.thresholds.enforce) {
    buffer.writeln(
      '**Mode:** `enforce` — a missed threshold fails the '
      '`Test & Coverage` job.',
    );
  } else {
    buffer.writeln(
      '**Mode:** `report_only` — thresholds are reported for observation and '
      'do not block the merge yet '
      '(`tool/ci/coverage_thresholds.yaml`).',
    );
  }
  buffer
    ..writeln()
    ..writeln('| Scope | Coverage | Threshold | Status |')
    ..writeln('| :--- | ---: | ---: | :--- |')
    ..writeln(
      '| `lib/` overall | ${_percent(report.overall)} '
      '(${report.overall.covered}/${report.overall.total}) '
      '| ${report.overallGateConfigured ? _threshold(report.thresholds.total.minPercent) : '–'} '
      '| ${_status(report.overallGatePassed)} |',
    )
    ..writeln(
      '| Branches | ${_branchPercent(report.branch)} '
      '(${report.branch.covered}/${report.branch.total}) '
      '| ${report.branchGateConfigured ? _threshold(report.thresholds.branch.minPercent) : '–'} '
      '| ${_status(report.branchGatePassed)} |',
    );

  if (report.diff == null) {
    buffer.writeln('| PR diff | – | – | not a PR run |');
  } else if (report.diff!.stats.total == 0) {
    buffer.writeln('| PR diff | no executable changes | – | – |');
  } else {
    final diff = report.diff!;
    final threshold = report.diffGateApplicable
        ? '${_threshold(report.thresholds.diff.minPercent)} '
              '(${diff.stats.total} changed lines)'
        : 'ignored (< ${report.thresholds.diff.minChangedLines} lines)';
    buffer.writeln(
      '| PR diff | ${_percent(diff.stats)} '
      '(${diff.stats.covered}/${diff.stats.total}) | $threshold '
      '| ${_status(report.diffGatePassed)} |',
    );
  }

  if (report.newFiles == null) {
    buffer.writeln('| New files | – | – | not a PR run |');
  } else if (report.newFiles!.stats.total == 0 &&
      report.newFiles!.missing.isEmpty) {
    buffer.writeln('| New files | no added production files | – | – |');
  } else {
    final newFiles = report.newFiles!;
    buffer.writeln(
      '| New files | ${_percent(newFiles.stats)} '
      '(${newFiles.stats.covered}/${newFiles.stats.total}) | '
      '${_threshold(report.thresholds.newFiles.minPercent)} '
      '| ${_status(report.newFilesGatePassed)} |',
    );
  }

  buffer
    ..writeln()
    ..writeln('### Directory floors')
    ..writeln()
    ..writeln('| Directory | Coverage | Floor | Status |')
    ..writeln('| :--- | ---: | ---: | :--- |');
  for (final directory in report.directories) {
    buffer.writeln(
      '| `${directory.path}` | ${_percent(directory.stats)} '
      '(${directory.stats.covered}/${directory.stats.total}) '
      '| ${_threshold(directory.minPercent)} '
      '| ${directory.stats.total == 0 ? '–' : _status(directory.passed)} |',
    );
  }

  if (report.diff != null && report.diff!.hasUncoveredLines) {
    buffer
      ..writeln()
      ..writeln('### Uncovered lines in the PR diff')
      ..writeln()
      ..writeln('| File | Uncovered lines |')
      ..writeln('| :--- | :--- |');
    for (final file in report.diff!.files) {
      if (file.uncoveredLines.isEmpty) {
        continue;
      }
      buffer.writeln('| `${file.path}` | ${_ranges(file.uncoveredLines)} |');
    }
  } else if (report.diff != null) {
    buffer
      ..writeln()
      ..writeln('No uncovered executable lines in the PR diff.');
  }

  final newFiles = report.newFiles;
  if (newFiles != null && newFiles.hasUncoveredLines) {
    buffer
      ..writeln()
      ..writeln('### Uncovered lines in added files')
      ..writeln()
      ..writeln('| File | Uncovered lines |')
      ..writeln('| :--- | :--- |');
    for (final file in newFiles.files) {
      if (file.uncoveredLines.isEmpty) {
        continue;
      }
      buffer.writeln('| `${file.path}` | ${_ranges(file.uncoveredLines)} |');
    }
  }
  if (newFiles != null && newFiles.missing.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('### Added files missing from the LCOV')
      ..writeln();
    for (final path in newFiles.missing) {
      buffer.writeln('- `$path`');
    }
  }

  if (report.misses.isEmpty) {
    buffer
      ..writeln()
      ..writeln('All configured thresholds are met.');
  } else {
    buffer
      ..writeln()
      ..writeln('### Missed thresholds')
      ..writeln();
    for (final miss in report.misses) {
      buffer.writeln('- $miss');
    }
  }

  if (runUrl != null) {
    buffer
      ..writeln()
      ..writeln('[Full run and HTML report]($runUrl)');
  }

  return buffer.toString();
}

/// `::warning` annotations rendered on the Files Changed tab. Contiguous
/// uncovered lines collapse into one range so a file with a big untested block
/// does not produce a wall of notices.
List<String> buildAnnotations(CoverageReport report, {int limit = 50}) {
  const message = 'Uncovered lines in PR diff';
  final annotations = <String>[];

  for (final file in report.diff?.files ?? const <DiffFileResult>[]) {
    for (final range in _rangesOf(file.uncoveredLines)) {
      annotations.add(
        '::warning file=${file.path},line=${range.$1},endLine=${range.$2}'
        '::$message',
      );
      if (annotations.length >= limit) {
        return annotations;
      }
    }
  }

  return annotations;
}

String _percent(CoverageStats stats) => '${stats.percent.toStringAsFixed(1)}%';

String _branchPercent(BranchStats stats) =>
    '${stats.percent.toStringAsFixed(1)}%';

String _threshold(double value) => '${value.toStringAsFixed(1)}%';

String _status(bool passed) => passed ? 'pass' : '**fail**';

String _ranges(List<int> lines) => _rangesOf(lines)
    .map((range) {
      return range.$1 == range.$2 ? '${range.$1}' : '${range.$1}-${range.$2}';
    })
    .join(', ');

List<(int, int)> _rangesOf(List<int> sortedLines) {
  if (sortedLines.isEmpty) {
    return const [];
  }
  final ranges = <(int, int)>[];
  var start = sortedLines.first;
  var end = start;
  for (final line in sortedLines.skip(1)) {
    if (line == end + 1) {
      end = line;
    } else {
      ranges.add((start, end));
      start = line;
      end = line;
    }
  }
  ranges.add((start, end));
  return ranges;
}
