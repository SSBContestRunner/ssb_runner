import 'dart:convert';

import 'package:glob/glob.dart';
import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/preflight/change_set.dart';

/// How the local PR coverage gate should run the test suite.
enum CoverageSelectionKind { allTests, selectedTests, skip, error }

/// Result of selecting tests for the local coverage gate.
class CoverageSelection {
  const new({
    required this.kind,
    this.testFiles = const <String>[],
    this.addedLibFiles = const <String>[],
    this.message = '',
  });

  final CoverageSelectionKind kind;
  final List<String> testFiles;
  final List<String> addedLibFiles;
  final String message;

  bool get isError => kind == CoverageSelectionKind.error;
}

/// Selects changed test files relative to [changes], or reports why the gate
/// cannot run (for example a lib change with no accompanying test).
CoverageSelection selectCoverage({
  required ChangeSet changes,
  required bool allTests,
  required Set<String> addedLibFiles,
  required List<Glob> excludeGlobs,
  required bool Function(String path) fileExists,
}) {
  if (!changes.touchesCoverageInputs) {
    return const CoverageSelection(
      kind: CoverageSelectionKind.skip,
      message: 'No lib/ or test/ changes; skipping the coverage gate.',
    );
  }
  final newProductionFiles = <String>[
    for (final path in addedLibFiles)
      if (path.startsWith('lib/') &&
          path.endsWith('.dart') &&
          !excludeGlobs.any((glob) => glob.matches(path)))
        path,
  ]..sort();
  if (allTests) {
    return CoverageSelection(
      kind: CoverageSelectionKind.allTests,
      addedLibFiles: newProductionFiles,
    );
  }
  final changedTests = <String>[
    for (final path in changes.paths)
      if (path.startsWith('test/') &&
          path.endsWith('_test.dart') &&
          path != 'test/.coverage_all_files_test.dart' &&
          fileExists(path))
        path,
  ]..sort();
  if (changedTests.isNotEmpty) {
    return CoverageSelection(
      kind: CoverageSelectionKind.selectedTests,
      testFiles: changedTests,
      addedLibFiles: newProductionFiles,
    );
  }
  if (!changes.touchesLib) {
    return const CoverageSelection(
      kind: CoverageSelectionKind.skip,
      message:
          'No test files or production lib changes; skipping the coverage '
          'gate.',
    );
  }
  final buffer = StringBuffer(
    'No changed test files were found for this lib/ change. ',
  );
  if (newProductionFiles.isNotEmpty) {
    buffer.write(
      'New production file(s) without changed tests: '
      '${newProductionFiles.join(', ')}. ',
    );
  }
  buffer.write('Add tests or pass --all-tests to run the full suite.');
  return CoverageSelection(
    kind: CoverageSelectionKind.error,
    message: buffer.toString(),
    addedLibFiles: newProductionFiles,
  );
}

/// Builds a temporary coverage policy that enforces only the two gates a local
/// incremental test run can prove: PR diff and new files. Overall, branch and
/// directory floors need the full suite and remain enforced in CI.
String buildLocalCoverageConfig(CoverageThresholds thresholds) {
  final buffer = StringBuffer()
    ..writeln(
      '# Temporary local preflight policy: only the PR diff and new-file',
    )
    ..writeln('# gates are enforced. Global, directory and branch floors need')
    ..writeln('# the full suite and stay enforced in CI.')
    ..writeln('mode: enforce');
  if (thresholds.exclusions.isEmpty) {
    buffer.writeln('exclude: []');
  } else {
    buffer.writeln('exclude:');
    for (final rule in thresholds.exclusions) {
      buffer
        ..writeln('  - pattern: ${jsonEncode(rule.pattern)}')
        ..writeln('    category: ${jsonEncode(rule.category)}')
        ..writeln('    reason: ${jsonEncode(rule.reason)}');
    }
  }
  buffer
    ..writeln('diff:')
    ..writeln('  min_percent: ${thresholds.diff.minPercent}')
    ..writeln('  min_changed_lines: ${thresholds.diff.minChangedLines}')
    ..writeln('new_files:')
    ..writeln('  min_percent: ${thresholds.newFiles.minPercent}')
    ..writeln('branch:')
    ..writeln('  min_percent: 0')
    ..writeln('directories: []')
    ..writeln('total:')
    ..writeln('  min_percent: 0');
  return buffer.toString();
}
