import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/anchor.dart';
import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/preflight/change_set.dart';
import 'package:ssb_ci/src/preflight/coverage_selection.dart';
import 'package:ssb_ci/src/preflight/errors.dart';
import 'package:ssb_ci/src/preflight/preflight_plan.dart';
import 'package:ssb_ci/src/preflight/toolchain.dart';
import 'package:yaml/yaml.dart';

/// Parsed command-line options for one preflight invocation.
class PreflightOptions {
  const new({
    required this.repoRoot,
    required this.fast,
    required this.pr,
    required this.staged,
    required this.allTests,
    this.baseRef,
  });

  final String repoRoot;
  final bool fast;
  final bool pr;
  final bool staged;
  final bool allTests;
  final String? baseRef;
}

/// Captured exit code and combined output of an executed command.
class ProcessOutput {
  const new({required this.exitCode, required this.output});

  final int exitCode;
  final String output;
}

/// Runs child processes for the preflight commands.
abstract class ProcessExecutor {
  Future<ProcessOutput> run(
    ToolCommand command,
    List<String> arguments, {
    required String workingDirectory,
  });
}

/// Streams child output to the terminal while capturing it for diagnostics.
class SystemCommandExecutor implements ProcessExecutor {
  const new();

  @override
  Future<ProcessOutput> run(
    ToolCommand command,
    List<String> arguments, {
    required String workingDirectory,
  }) async {
    final process = await Process.start(command.executable, <String>[
      ...command.leadingArgs,
      ...arguments,
    ], workingDirectory: workingDirectory);
    final output = StringBuffer();
    Future<void> pump(Stream<List<int>> stream, IOSink sink) async {
      await for (final chunk in stream.transform(utf8.decoder)) {
        sink.write(chunk);
        output.write(chunk);
      }
    }

    final outDone = pump(process.stdout, stdout);
    final errDone = pump(process.stderr, stderr);
    final exitCode = await process.exitCode;
    await Future.wait(<Future<void>>[outDone, errDone]);
    return ProcessOutput(exitCode: exitCode, output: output.toString());
  }
}

/// Orchestrates the local `--fast` and `--pr` preflight modes.
class PreflightRunner {
  new({
    required this.repoRoot,
    ProcessExecutor? executor,
    CommandLocator? locator,
    this._toolchain,
  }) : _executor = executor ?? const SystemCommandExecutor(),
       _locator = locator ?? CommandLocator.fromEnvironment();

  final String repoRoot;
  final ProcessExecutor _executor;
  final CommandLocator _locator;
  final Toolchain? _toolchain;

  Future<int> run(PreflightOptions options) async {
    final git = GitClient(repoRoot: repoRoot);
    String? baseRef;
    final Set<String> changedPaths;
    if (options.staged) {
      changedPaths = git.stagedChanges();
    } else if (options.pr) {
      final requestedBase =
          options.baseRef ??
          Platform.environment['PREFLIGHT_BASE_REF'] ??
          git.inferBaseRef();
      baseRef = git.resolveMergeBase(requestedBase);
      changedPaths = git.changesSince(baseRef);
    } else {
      changedPaths = git.workingTreeChanges();
    }
    final changes = ChangeSet(changedPaths);
    if (changes.isEmpty && (options.staged || options.pr)) {
      stdout.writeln(
        'Preflight: no ${options.staged ? 'staged' : 'branch'} changes; '
        'nothing to check.',
      );
      return 0;
    }
    if (changes.isDocOnly) {
      stdout.writeln('Preflight: documentation-only change; skipping checks.');
      return 0;
    }

    final toolchain = _toolchain ?? Toolchain.resolve(repoRoot: repoRoot);
    final tempDir = Directory.systemTemp.createTempSync('ssb_preflight_');
    try {
      final plan = buildFastPlan(
        repoRoot: repoRoot,
        changes: changes,
        staged: options.staged,
        baseRef: baseRef,
        toolchain: toolchain,
        locator: _locator,
        reportDir: p.join(tempDir.path, 'quality-report'),
      );
      for (final note in plan.notes) {
        stdout.writeln('Preflight note: $note');
      }
      final failures = <String>[];
      for (final step in plan.steps) {
        final result = await _runStep(step);
        if (result.exitCode != 0) {
          failures.add('${step.label} (exit ${result.exitCode})');
          stderr.writeln(
            'Preflight step failed: ${step.label} '
            '(exit ${result.exitCode})',
          );
        }
      }
      if (failures.isNotEmpty) {
        stderr.writeln('Preflight fast checks failed: ${failures.join(', ')}');
        return 1;
      }
      if (options.pr) {
        final coverageCode = await _runCoverage(
          git: git,
          changes: changes,
          baseRef: baseRef!,
          toolchain: toolchain,
          tempDir: tempDir,
          allTests: options.allTests,
        );
        if (coverageCode != 0) {
          return coverageCode;
        }
      }
      stdout.writeln('\nPreflight passed.');
      return 0;
    } finally {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  }

  Future<int> _runCoverage({
    required GitClient git,
    required ChangeSet changes,
    required String baseRef,
    required Toolchain toolchain,
    required Directory tempDir,
    required bool allTests,
  }) async {
    final thresholds = _loadThresholds();
    final selection = selectCoverage(
      changes: changes,
      allTests: allTests,
      addedLibFiles: git.addedFilesSince(baseRef, scope: 'lib'),
      excludeGlobs: thresholds.excludeGlobs,
      fileExists: (path) => File(p.join(repoRoot, path)).existsSync(),
    );
    if (selection.kind == CoverageSelectionKind.skip) {
      stdout.writeln('\n${selection.message}');
      return 0;
    }
    if (selection.isError) {
      stderr.writeln('\n${selection.message}');
      return 1;
    }

    const anchorPath = 'test/.coverage_all_files_test.dart';
    final anchorFile = File(p.join(repoRoot, anchorPath));
    final lcovFile = File(p.join(repoRoot, 'coverage', 'lcov.info'));
    final lcovExisted = lcovFile.existsSync();
    try {
      generateCoverageAnchor(
        repoRoot: repoRoot,
        excludePatterns: thresholds.excludePatterns,
        outputPath: anchorPath,
      );
      if (lcovFile.existsSync()) {
        lcovFile.deleteSync();
      }
      final testArguments = <String>[
        'test',
        '--coverage',
        if (selection.kind == CoverageSelectionKind.selectedTests) ...<String>[
          ...selection.testFiles,
          anchorPath,
        ],
      ];
      final testResult = await _runStep(
        PlannedStep(
          label: selection.kind == CoverageSelectionKind.allTests
              ? 'flutter test (all tests)'
              : 'flutter test (changed tests)',
          command: toolchain.flutter,
          arguments: testArguments,
          workingDirectory: repoRoot,
        ),
      );
      if (testResult.exitCode != 0) {
        stderr.writeln(
          'Preflight: flutter test failed with exit code '
          '${testResult.exitCode}.',
        );
        return testResult.exitCode;
      }

      final configFile = File(
        p.join(tempDir.path, 'coverage_thresholds.local.yaml'),
      )..writeAsStringSync(buildLocalCoverageConfig(thresholds));
      stdout
        ..writeln(
          '\n==> local coverage gate: PR diff >= '
          '${thresholds.diff.minPercent}%, new files == '
          '${thresholds.newFiles.minPercent}%',
        )
        ..writeln(
          'Overall, branch and directory floors need the full suite and stay '
          'enforced in CI.',
        );
      final reportResult = await _runStep(
        PlannedStep(
          label: 'coverage report',
          command: toolchain.dart,
          arguments: <String>[
            'run',
            'bin/coverage.dart',
            'report',
            '--repo',
            '../..',
            '--config',
            configFile.path,
            '--filtered-lcov',
            p.join(tempDir.path, 'lcov.filtered.info'),
            '--report-dir',
            p.join(tempDir.path, 'coverage-report'),
            '--base-ref',
            baseRef,
          ],
          workingDirectory: p.join(repoRoot, 'tool', 'ci'),
        ),
      );
      final summaryFile = File(
        p.join(tempDir.path, 'coverage-report', 'summary.md'),
      );
      if (summaryFile.existsSync()) {
        stdout
          ..writeln()
          ..writeln(summaryFile.readAsStringSync());
      }
      if (reportResult.exitCode == 0) {
        return 0;
      }
      stderr.writeln(
        '\nPreflight: local coverage gate failed. New files must reach '
        '${thresholds.newFiles.minPercent}% and the PR diff must reach '
        '${thresholds.diff.minPercent}%; fix the uncovered lines listed above.',
      );
      return reportResult.exitCode;
    } finally {
      if (anchorFile.existsSync()) {
        anchorFile.deleteSync();
      }
      if (!lcovExisted && lcovFile.existsSync()) {
        lcovFile.deleteSync();
      }
    }
  }

  Future<ProcessOutput> _runStep(PlannedStep step) async {
    stdout.writeln('\n==> ${step.label}: ${step.displayCommand}');
    try {
      return await _executor.run(
        step.command,
        step.arguments,
        workingDirectory: step.workingDirectory,
      );
    } on Object catch (error) {
      stderr.writeln('Preflight: could not execute ${step.label}: $error');
      return const ProcessOutput(exitCode: 127, output: '');
    }
  }

  CoverageThresholds _loadThresholds() {
    final file = File(
      p.join(repoRoot, 'tool', 'ci', 'coverage_thresholds.yaml'),
    );
    if (!file.existsSync()) {
      throw PreflightException('Coverage policy not found: ${file.path}');
    }
    final parsed = loadYaml(file.readAsStringSync());
    if (parsed is! YamlMap) {
      throw const PreflightException('Coverage policy is not a YAML mapping.');
    }
    return CoverageThresholds.parse(parsed);
  }
}
