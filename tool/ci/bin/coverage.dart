import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/anchor.dart';
import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/git_diff.dart';
import 'package:ssb_ci/src/lcov.dart';
import 'package:ssb_ci/src/metrics.dart';
import 'package:ssb_ci/src/report.dart';
import 'package:yaml/yaml.dart';

/// Entry point for the CI-only quality tooling. Kept in its own package so
/// `dart run` never loads the app's native build hooks.
void main(List<String> arguments) {
  if (arguments.isEmpty ||
      arguments.first == '--help' ||
      arguments.first == '-h') {
    _printUsage();
    exit(arguments.isEmpty ? 64 : 0);
  }

  final rest = arguments.sublist(1);
  switch (arguments.first) {
    case 'anchor':
      _runAnchor(rest);
    case 'report':
      _runReport(rest);
    default:
      stderr.writeln('Unknown command "${arguments.first}".');
      _printUsage();
      exit(64);
  }
}

void _runAnchor(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'config',
      defaultsTo: 'tool/ci/coverage_thresholds.yaml',
      help: 'Coverage policy, relative to the repository root.',
    )
    ..addOption(
      'output',
      defaultsTo: 'test/.coverage_all_files_test.dart',
      help: 'Anchor test file, relative to the repository root.',
    );
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final thresholds = _loadThresholds(repoRoot, args['config'] as String);

  generateCoverageAnchor(
    repoRoot: repoRoot,
    excludePatterns: thresholds.excludePatterns,
    outputPath: args['output'] as String,
  );
}

void _runReport(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'config',
      defaultsTo: 'tool/ci/coverage_thresholds.yaml',
      help: 'Coverage policy, relative to the repository root.',
    )
    ..addOption(
      'lcov',
      defaultsTo: 'coverage/lcov.info',
      help: 'Raw LCOV written by `flutter test --coverage`.',
    )
    ..addOption(
      'filtered-lcov',
      defaultsTo: 'coverage/lcov.filtered.info',
      help: 'Filtered LCOV consumed by genhtml and Codecov.',
    )
    ..addOption(
      'report-dir',
      defaultsTo: 'coverage/report',
      help: 'Where summary.md and pr-comment.md are written.',
    )
    ..addOption(
      'base-ref',
      help: 'PR base revision used for diff coverage. Omit on push runs.',
    )
    ..addOption('run-url', help: 'Link added to the PR comment.');
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final thresholds = _loadThresholds(repoRoot, args['config'] as String);

  final rawLcovPath = _resolve(repoRoot, args['lcov'] as String);
  if (!File(rawLcovPath).existsSync()) {
    stderr.writeln('No LCOV file at $rawLcovPath.');
    exit(1);
  }

  final filtered = LcovFile.read(
    rawLcovPath,
    repoRoot: repoRoot,
  ).filtered(excludePatterns: thresholds.excludePatterns);

  final filteredPath = _resolve(repoRoot, args['filtered-lcov'] as String);
  filtered.write(filteredPath);

  final baseRef = args['base-ref'] as String?;
  DiffResult? diff;
  NewFilesResult? newFiles;
  if (baseRef != null && baseRef.isNotEmpty) {
    diff = diffCoverage(
      addedLines: addedLines(repoRoot: repoRoot, baseRef: baseRef),
      filteredLcov: filtered,
      excludes: thresholds.excludeGlobs,
    );
    newFiles = newFileCoverage(
      repoRoot: repoRoot,
      addedFiles: addedFiles(repoRoot: repoRoot, baseRef: baseRef),
      filteredLcov: filtered,
      excludes: thresholds.excludeGlobs,
    );
  }

  final report = buildReport(
    thresholds: thresholds,
    filteredLcov: filtered,
    diff: diff,
    newFiles: newFiles,
  );

  final summary = buildSummaryMarkdown(
    report,
    runUrl: args['run-url'] as String?,
  );
  final reportDir = _resolve(repoRoot, args['report-dir'] as String);
  Directory(reportDir).createSync(recursive: true);
  File(p.join(reportDir, 'summary.md')).writeAsStringSync(summary);
  File(p.join(reportDir, 'pr-comment.md')).writeAsStringSync(summary);

  final annotations = buildAnnotations(report);
  if (annotations.isEmpty) {
    stdout.writeln('Coverage annotations: none.');
  } else {
    annotations.forEach(stdout.writeln);
  }

  final stepSummary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (stepSummary != null && stepSummary.isNotEmpty) {
    File(stepSummary).writeAsStringSync(summary, mode: FileMode.append);
  }

  stdout
    ..writeln('Coverage mode: ${thresholds.mode}')
    ..writeln(
      'Filtered LCOV: ${filtered.records.length} files, '
      '${report.overall.covered}/${report.overall.total} lines covered '
      '(${report.overall.percent.toStringAsFixed(1)}%), '
      '${report.branch.covered}/${report.branch.total} branches covered '
      '(${report.branch.percent.toStringAsFixed(1)}%)',
    )
    ..writeln('Filtered LCOV written to $filteredPath')
    ..writeln('Summary written to $reportDir/summary.md');

  if (report.misses.isNotEmpty) {
    stdout.writeln('Missed thresholds (${thresholds.mode}):');
    for (final miss in report.misses) {
      stdout.writeln('  - $miss');
    }
    if (thresholds.enforce) {
      exit(1);
    }
  }
}

String _repoRoot(ArgResults args) =>
    p.normalize(p.absolute(args['repo'] as String));

String _resolve(String repoRoot, String path) =>
    p.isAbsolute(path) ? path : p.join(repoRoot, path);

CoverageThresholds _loadThresholds(String repoRoot, String configPath) {
  final file = File(_resolve(repoRoot, configPath));
  if (!file.existsSync()) {
    stderr.writeln('Coverage policy not found: ${file.path}');
    exit(1);
  }
  return CoverageThresholds.parse(loadYaml(file.readAsStringSync()) as YamlMap);
}

void _printUsage() {
  stdout.writeln('''
Usage: dart run tool/ci/bin/coverage.dart <command> [options]

Commands:
  anchor   Generate the temporary test/.coverage_all_files_test.dart anchor.
  report   Filter coverage/lcov.info and evaluate the coverage thresholds.
''');
}
