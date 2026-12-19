import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/anchor.dart';
import 'package:ssb_ci/src/artifact.dart';
import 'package:ssb_ci/src/changed_tests.dart';
import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/gate.dart';
import 'package:ssb_ci/src/git_diff.dart';
import 'package:ssb_ci/src/lcov.dart';
import 'package:ssb_ci/src/metrics.dart';
import 'package:ssb_ci/src/native_prebuild.dart';
import 'package:ssb_ci/src/report.dart';
import 'package:ssb_ci/src/timing.dart';
import 'package:ssb_ci/src/timing_environment.dart';
import 'package:ssb_ci/src/timing_trend.dart';
import 'package:yaml/yaml.dart';

/// Exit code for an invalid or missing coverage report.
const int reportGenerationFailureExitCode = 2;

/// Entry point for the CI-only quality tooling. Kept in its own package so
/// `dart run` never loads the app's native build hooks.
Future<void> main(List<String> arguments) async {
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
    case 'unavailable':
      _runUnavailable(rest);
    case 'run-full-suite':
      await _runFullSuite(rest);
    case 'judge-duration':
      _runJudgeDuration(rest);
    case 'verify-artifact':
      _runVerifyArtifact(rest);
    case 'verify-sonar-inputs':
      _runVerifySonarInputs(rest);
    case 'finalize-gate':
      _runFinalizeGate(rest);
    case 'changed-tests':
      await _runChangedTests(rest);
    case 'native-verify':
      _runNativeVerify(rest);
    case 'native-reuse':
      await _runNativeReuse(rest);
    case 'timing-record-analysis':
      _runTimingRecordAnalysis(rest);
    case 'timing-trend':
      _runTimingTrend(rest);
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
      help: 'Filtered LCOV consumed by genhtml, Sonar and Codecov.',
    )
    ..addOption(
      'report-dir',
      defaultsTo: 'coverage/report',
      help: 'Where summary.md, pr-comment.md and manifest.json are written.',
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
  final filteredPath = _resolve(repoRoot, args['filtered-lcov'] as String);
  final reportDir = _resolve(repoRoot, args['report-dir'] as String);
  final baseRef = args['base-ref'] as String?;
  final runUrl = args['run-url'] as String?;
  final headSha = _gitHeadSha(repoRoot);
  final runId = Platform.environment['GITHUB_RUN_ID'];
  final runAttempt = Platform.environment['GITHUB_RUN_ATTEMPT'];

  // Never leave a previous report or filtered LCOV behind if this attempt
  // fails to produce a complete new one.
  _deleteIfExists(filteredPath);
  _deleteIfExists(p.join(reportDir, coverageManifestFileName));
  _deleteIfExists(p.join(reportDir, coverageStatusFileName));
  _deleteIfExists(p.join(reportDir, 'summary.md'));
  _deleteIfExists(p.join(reportDir, 'pr-comment.md'));

  Never failGeneration(String reason) {
    writeUnavailableReport(
      reportDir: reportDir,
      commit: headSha,
      reason: reason,
      runUrl: runUrl,
      runId: runId,
      runAttempt: runAttempt,
      baseRef: baseRef,
    );
    stderr
      ..writeln('Coverage report unavailable: $reason')
      ..writeln('Summary written to $reportDir/summary.md');
    exit(reportGenerationFailureExitCode);
  }

  try {
    if (!File(rawLcovPath).existsSync()) {
      failGeneration('No LCOV file at $rawLcovPath');
    }
    final rawLcov = LcovFile.read(rawLcovPath, repoRoot: repoRoot);
    final filtered = rawLcov.filtered(
      excludePatterns: thresholds.excludePatterns,
    );
    final filteredContent = filtered.serialize();
    final validationErrors = validateProductionLcov(
      repoRoot: repoRoot,
      content: filteredContent,
      requireBranches: thresholds.branch.minPercent > 0,
    );
    if (validationErrors.isNotEmpty) {
      failGeneration(
        'Filtered LCOV is incomplete: ${validationErrors.join('; ')}',
      );
    }

    DiffResult? diff;
    NewFilesResult? newFiles;
    if (baseRef != null && baseRef.isNotEmpty) {
      try {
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
      } on ProcessException catch (error) {
        failGeneration(
          'Could not compute PR diff against $baseRef: ${error.message}',
        );
      }
    }

    final report = buildReport(
      thresholds: thresholds,
      filteredLcov: filtered,
      diff: diff,
      newFiles: newFiles,
    );
    final summary = buildSummaryMarkdown(
      report,
      runUrl: runUrl,
      commitSha: headSha,
    );
    final filteredFile = File(filteredPath);
    filteredFile.parent.createSync(recursive: true);
    filteredFile.writeAsStringSync(filteredContent);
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
      File(stepSummary).writeAsStringSync('$summary\n', mode: FileMode.append);
    }

    final passed = report.misses.isEmpty;
    final status = passed ? 'passed' : 'threshold_failed';
    final manifest = CoverageManifest(
      schemaVersion: coverageManifestSchemaVersion,
      status: status,
      reportValid: true,
      commit: headSha,
      runId: runId,
      runAttempt: runAttempt,
      baseRef: baseRef,
      filteredLcovPath: p
          .relative(filteredPath, from: repoRoot)
          .replaceAll(r'\', '/'),
      filteredLcovSha256: sha256Hex(filteredFile),
      filteredLcovBytes: filteredFile.lengthSync(),
      records: filtered.records.length,
      totalLines: report.overall.total,
      coveredLines: report.overall.covered,
      totalBranches: report.branch.total,
      coveredBranches: report.branch.covered,
      thresholdsPassed: passed,
      misses: report.misses,
      generatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    final manifestJson = const JsonEncoder.withIndent('  ')
        .convert(manifest.toJson());
    File(p.join(reportDir, coverageManifestFileName))
        .writeAsStringSync('$manifestJson\n');
    File(p.join(reportDir, coverageStatusFileName))
        .writeAsStringSync('$manifestJson\n');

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
      ..writeln('Summary written to $reportDir/summary.md')
      ..writeln('Report status: $status');
    if (report.misses.isNotEmpty) {
      stdout.writeln('Missed thresholds (${thresholds.mode}):');
      for (final miss in report.misses) {
        stdout.writeln('  - $miss');
      }
      if (thresholds.enforce) {
        exit(1);
      }
    }
  } on Object catch (error) {
    failGeneration('Report generation failed: $error');
  }
}

void _runUnavailable(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'reason',
      defaultsTo: 'coverage report was not generated',
      help: 'Why the report is unavailable.',
    )
    ..addOption(
      'report-dir',
      defaultsTo: 'coverage/report',
      help: 'Where summary.md, pr-comment.md and status files are written.',
    )
    ..addOption('run-url', help: 'Link added to the PR comment.');
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final reportDir = _resolve(repoRoot, args['report-dir'] as String);
  final headSha = _gitHeadSha(repoRoot);
  writeUnavailableReport(
    reportDir: reportDir,
    commit: headSha,
    reason: args['reason'] as String,
    runUrl: args['run-url'] as String?,
    runId: Platform.environment['GITHUB_RUN_ID'],
    runAttempt: Platform.environment['GITHUB_RUN_ATTEMPT'],
  );
  stdout.writeln('Wrote unavailable coverage summary to $reportDir');
  exit(reportGenerationFailureExitCode);
}

Future<void> _runFullSuite(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'result',
      defaultsTo: 'coverage/full-suite-result.json',
      help: 'Where the timing and hook observation JSON is written.',
    )
    ..addOption(
      'timing-summary',
      defaultsTo: 'coverage/test-timing-summary.json',
      help: 'Where the versioned test timing summary JSON is written.',
    )
    ..addOption(
      'timing-markdown',
      defaultsTo: 'coverage/test-timing-summary.md',
      help: 'Where the test timing job-summary markdown is written.',
    )
    ..addOption(
      'concurrency',
      help: 'Number of test runners (one per core in CI).',
    )
    ..addOption(
      'budget-seconds',
      defaultsTo: '300',
      help: 'Budget recorded in the result for downstream judging.',
    )
    ..addOption('flutter', defaultsTo: 'flutter', help: 'Flutter executable.')
    ..addOption(
      'seed',
      defaultsTo: 'random',
      help: 'Test ordering seed argument.',
    );
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final resultPath = _resolve(repoRoot, args['result'] as String);
  final timingSummaryPath = _resolve(
    repoRoot,
    args['timing-summary'] as String,
  );
  final timingMarkdownPath = _resolve(
    repoRoot,
    args['timing-markdown'] as String,
  );
  final budgetSeconds = int.tryParse(args['budget-seconds'] as String) ?? 300;
  final concurrency = args['concurrency'] as String?;
  const coverageArguments = <String>[
    '--no-pub',
    '--coverage',
    '--branch-coverage',
  ];

  Directory? reporterDir;
  String? eventsPath;
  final reporterReasons = <String>[];
  try {
    reporterDir = Directory.systemTemp.createTempSync('ssb_test_timing_');
    File(p.join(reporterDir.path, '.write-probe'))
      ..writeAsStringSync('ok')
      ..deleteSync();
    eventsPath = p.join(reporterDir.path, 'test-events.json');
  } on Object {
    reporterReasons.add('reporter_temp_dir_not_writable');
    _deleteDirectoryIfExists(reporterDir);
    reporterDir = null;
    eventsPath = null;
  }
  final argumentsList = <String>[
    'test',
    ...coverageArguments,
    '--test-randomize-ordering-seed',
    args['seed'] as String,
    if (concurrency != null && concurrency.isNotEmpty) ...<String>[
      '--concurrency',
      concurrency,
    ],
    if (eventsPath != null) '--file-reporter=json:$eventsPath',
  ];
  final before = snapshotHookState(repoRoot);
  final stopwatch = Stopwatch()..start();
  ProcessResultLike result;
  try {
    result = await _runStreamingProcess(
      args['flutter'] as String,
      argumentsList,
      workingDirectory: repoRoot,
    );
  } on Object catch (error) {
    stopwatch.stop();
    final durationMs = stopwatch.elapsedMilliseconds;
    final changedRecords = changedHookRecords(
      before,
      snapshotHookState(repoRoot),
    );
    final staleInputs = staleHookInputs(repoRoot);
    final payload = <String, Object?>{
      'command': <String>['flutter', ...argumentsList],
      'exit_code': 1,
      'duration_ms': durationMs,
      'budget_seconds': budgetSeconds,
      'within_budget': false,
      'random_seed': null,
      'native_rebuild_detected': false,
      'changed_native_records': const <String>[],
      'stale_inputs': staleInputs,
      'error': '$error',
    };
    _writeJson(resultPath, payload);
    _writeTimingSummaryFiles(
      repoRoot: repoRoot,
      summaryPath: timingSummaryPath,
      markdownPath: timingMarkdownPath,
      environment: Platform.environment,
      concurrency: int.tryParse(concurrency ?? ''),
      budgetSeconds: budgetSeconds,
      durationMs: durationMs,
      exitCode: 1,
      randomSeed: null,
      changedRecords: changedRecords,
      staleInputs: staleInputs,
      reporter: ReporterTiming.unavailable('flutter_process_not_started'),
      extraReasons: <String>['flutter_process_not_started', ...reporterReasons],
      coverageParameters: coverageArguments,
    );
    _deleteDirectoryIfExists(reporterDir);
    stderr.writeln('Failed to start full test suite: $error');
    exit(1);
  }
  stopwatch.stop();
  final after = snapshotHookState(repoRoot);
  final changedRecords = changedHookRecords(before, after);
  final stale = staleHookInputs(repoRoot);
  final durationMs = stopwatch.elapsedMilliseconds;
  final seedMatches = RegExp(r'--test-randomize-ordering-seed[= ](\d+)')
      .allMatches(result.output);
  final seed = seedMatches.isEmpty
      ? null
      : seedMatches.map((match) => match.group(1)!).last;
  final withinBudget = durationMs <= budgetSeconds * 1000;
  final payload = <String, Object?>{
    'command': <String>['flutter', ...argumentsList],
    'exit_code': result.exitCode,
    'duration_ms': durationMs,
    'budget_seconds': budgetSeconds,
    'within_budget': withinBudget,
    'random_seed': seed,
    'native_rebuild_detected': changedRecords.isNotEmpty,
    'changed_native_records': changedRecords,
    'stale_inputs': stale,
  };
  _writeJson(resultPath, payload);
  ReporterTiming reporter;
  try {
    if (eventsPath == null) {
      reporter = ReporterTiming.unavailable('file_reporter_unavailable');
    } else {
      reporter = await parseReporterEventsFile(eventsPath, repoRoot: repoRoot);
    }
  } on Object catch (error) {
    reporter = ReporterTiming.unavailable('events_file_parse_failed');
    stderr.writeln('::warning::Test timing event parsing failed: $error');
  }
  _deleteDirectoryIfExists(reporterDir);
  _writeTimingSummaryFiles(
    repoRoot: repoRoot,
    summaryPath: timingSummaryPath,
    markdownPath: timingMarkdownPath,
    environment: Platform.environment,
    concurrency: int.tryParse(concurrency ?? ''),
    budgetSeconds: budgetSeconds,
    durationMs: durationMs,
    exitCode: result.exitCode,
    randomSeed: seed,
    changedRecords: changedRecords,
    staleInputs: stale,
    reporter: reporter,
    extraReasons: reporterReasons,
    coverageParameters: coverageArguments,
  );
  stdout
    ..writeln(
      'Full suite duration: ${(durationMs / 1000).toStringAsFixed(2)}s '
      '(budget: ${budgetSeconds}s)',
    )
    ..writeln('Random seed: ${seed ?? 'not reported'}')
    ..writeln(
      'Native hook records changed during timed run: '
      '${changedRecords.length}',
    )
    ..writeln('Test timing observability: ${reporter.status}');
  exit(result.exitCode);
}

void _runJudgeDuration(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'result',
      defaultsTo: 'coverage/full-suite-result.json',
      help: 'Full suite result JSON.',
    )
    ..addOption(
      'budget-seconds',
      defaultsTo: '300',
      help: 'Maximum duration in seconds.',
    );
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final resultFile = File(_resolve(repoRoot, args['result'] as String));
  if (!resultFile.existsSync()) {
    stderr.writeln('Full suite result not found: ${resultFile.path}');
    exit(2);
  }
  final decoded = jsonDecode(resultFile.readAsStringSync());
  if (decoded is! Map) {
    stderr.writeln('Full suite result is not a JSON object');
    exit(2);
  }
  final durationMs = (decoded['duration_ms'] as num?)?.toInt();
  if (durationMs == null) {
    stderr.writeln('Full suite result has no duration_ms');
    exit(2);
  }
  final budgetSeconds = int.tryParse(args['budget-seconds'] as String) ?? 300;
  final elapsedSeconds = durationMs / 1000;
  final passed = durationMs <= budgetSeconds * 1000;
  stdout.writeln(
    'Full suite duration: ${elapsedSeconds.toStringAsFixed(2)}s '
    '(budget: ${budgetSeconds}s)',
  );
  exit(passed ? 0 : 1);
}

void _runVerifyArtifact(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'artifact-dir',
      defaultsTo: 'coverage',
      help: 'Where the downloaded coverage artifact was extracted.',
    )
    ..addOption('commit', help: 'Expected commit SHA.')
    ..addOption('run-id', help: 'Expected workflow run id.')
    ..addOption('run-attempt', help: 'Expected workflow run attempt.');
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final artifactDir = _resolve(repoRoot, args['artifact-dir'] as String);
  final lcovPath = p
      .relative(p.join(artifactDir, 'lcov.filtered.info'), from: repoRoot)
      .replaceAll(r'\', '/');
  final commit = args['commit'] as String? ?? _gitHeadSha(repoRoot);
  final errors = validateCoverageArtifact(
    repoRoot: repoRoot,
    manifestPath: p.join(artifactDir, 'report', coverageManifestFileName),
    expectedCommit: commit,
    expectedRunId: args['run-id'] as String?,
    expectedRunAttempt: args['run-attempt'] as String?,
    expectedLcovPath: lcovPath,
  );
  if (errors.isNotEmpty) {
    for (final error in errors) {
      stderr.writeln('Invalid coverage artifact: $error');
    }
    exit(1);
  }
  stdout.writeln('Coverage artifact verified for commit $commit');
}

void _runVerifySonarInputs(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'artifact-dir',
      defaultsTo: 'coverage',
      help: 'Where the downloaded coverage artifact was extracted.',
    )
    ..addOption(
      'sonar-properties',
      defaultsTo: 'sonar-project.properties',
      help: 'SonarCloud configuration path.',
    )
    ..addOption('commit', help: 'Expected commit SHA.')
    ..addOption('run-id', help: 'Expected workflow run id.')
    ..addOption('run-attempt', help: 'Expected workflow run attempt.');
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final artifactDir = _resolve(repoRoot, args['artifact-dir'] as String);
  final lcovPath = p
      .relative(p.join(artifactDir, 'lcov.filtered.info'), from: repoRoot)
      .replaceAll(r'\', '/');
  final commit = args['commit'] as String? ?? _gitHeadSha(repoRoot);
  final errors = <String>[
    ...validateCoverageArtifact(
      repoRoot: repoRoot,
      manifestPath: p.join(artifactDir, 'report', coverageManifestFileName),
      expectedCommit: commit,
      expectedRunId: args['run-id'] as String?,
      expectedRunAttempt: args['run-attempt'] as String?,
      expectedLcovPath: lcovPath,
    ),
    ...validateCloudflareLcov(
      repoRoot: repoRoot,
      lcovPath: 'coverage/cloudflare.lcov',
      sonarPropertiesPath: _resolve(
        repoRoot,
        args['sonar-properties'] as String,
      ),
    ),
  ];
  if (errors.isNotEmpty) {
    for (final error in errors) {
      stderr.writeln('Invalid Sonar input: $error');
    }
    exit(1);
  }
  stdout.writeln('Sonar coverage inputs verified for commit $commit');
}

void _runFinalizeGate(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption('state', help: 'Stage results TSV file.')
    ..addOption('step-outcomes', help: 'Step outcomes TSV file.')
    ..addOption('event-name', defaultsTo: '', help: 'GitHub event name.')
    ..addFlag('publish-reports', help: 'Whether report publication is enabled.')
    ..addFlag(
      'pr-comment-required',
      help: 'Whether the PR comment update is required.',
    )
    ..addOption('commit', help: 'Commit SHA displayed in the summary.')
    ..addOption('run-url', help: 'Run URL displayed in the summary.')
    ..addOption('artifact-name', help: 'Published coverage artifact name.')
    ..addOption('report-status', help: 'Coverage report status.')
    ..addOption('json-output', help: 'Where to write the JSON gate result.');
  final args = parser.parse(arguments);
  final statePath = args['state'] as String? ?? '';
  final stateFile = File(statePath);
  final state = stateFile.existsSync()
      ? GateState.parse(stateFile.readAsStringSync())
      : const GateState(<String, GateStageResult>{});
  final outcomesPath = args['step-outcomes'] as String?;
  final outcomes = outcomesPath == null
      ? <String, String>{}
      : parseStepOutcomes(outcomesPath);
  final finalizer = GateFinalizer(
    state: state,
    stepOutcomes: outcomes,
    eventName: args['event-name'] as String? ?? '',
    publishReports: args['publish-reports'] as bool,
    prCommentRequired: args['pr-comment-required'] as bool,
  );
  final blockers = finalizer.blockers();
  final summary = renderGateSummary(
    finalizer: finalizer,
    blockers: blockers,
    commitSha: args['commit'] as String?,
    runUrl: args['run-url'] as String?,
    artifactName: args['artifact-name'] as String?,
    reportStatus: args['report-status'] as String?,
  );
  emitGateSummary(
    summary,
    jsonPath: args['json-output'] as String?,
    jsonPayload: <String, Object?>{
      'passed': blockers.isEmpty,
      'blockers': blockers,
      'stages': <Map<String, Object?>>[
        for (final stage in finalizer.requiredStages)
          if (state[stage] != null) state[stage]!.toJson(),
      ],
    },
  );
  if (blockers.isNotEmpty) {
    stderr.writeln('Coverage gate blocked: ${blockers.join('; ')}');
    exit(1);
  }
}

Future<void> _runChangedTests(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption('base-ref', help: 'PR base commit.')
    ..addOption(
      'output',
      defaultsTo: 'coverage/report/changed-tests.json',
      help: 'Where the changed-test rerun JSON is written.',
    )
    ..addOption(
      'rounds',
      defaultsTo: '$defaultChangedTestRounds',
      help: 'Number of randomized rerun rounds.',
    )
    ..addOption(
      'shard-size',
      defaultsTo: '$defaultChangedTestShardSize',
      help: 'Maximum test files per shard.',
    )
    ..addOption(
      'parallelism',
      help: 'Maximum concurrent shards (defaults to CPU count).',
    );
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final baseRef = args['base-ref'] as String? ?? '';
  final rounds =
      int.tryParse(args['rounds'] as String) ?? defaultChangedTestRounds;
  final shardSize =
      int.tryParse(args['shard-size'] as String) ?? defaultChangedTestShardSize;
  final parallelism = int.tryParse(args['parallelism'] as String? ?? '');
  final resultPath = _resolve(repoRoot, args['output'] as String);
  final runner = ChangedTestsRunner(
    repoRoot: repoRoot,
    baseRef: baseRef,
    outputPath: resultPath,
    rounds: rounds,
    shardSize: shardSize,
    parallelism: parallelism,
  );
  final result = await runner.run();
  exit(result.passed ? 0 : 1);
}

void _runNativeVerify(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption('result', help: 'Where to write the prebuild validation JSON.');
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final validation = validatePrebuild(repoRoot: repoRoot);
  final resultPath = args['result'] as String?;
  if (resultPath != null && resultPath.isNotEmpty) {
    _writeJson(_resolve(repoRoot, resultPath), validation.toJson());
  }
  if (validation.valid) {
    stdout.writeln(
      'Pinned Xiph prebuild ${validation.tag} is complete '
      '(${validation.fileCount} files, digest ${validation.digest})',
    );
    exit(0);
  }
  for (final error in validation.errors) {
    stderr.writeln('Native prebuild input invalid: $error');
  }
  if (validation.staleInputs.isNotEmpty) {
    stderr.writeln('Stale native inputs: ${validation.staleInputs.join(', ')}');
  }
  exit(1);
}

Future<void> _runNativeReuse(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'result',
      defaultsTo: 'coverage/native-reuse-result.json',
      help: 'Where the reuse verification JSON is written.',
    )
    ..addOption('flutter', defaultsTo: 'flutter', help: 'Flutter executable.')
    ..addOption(
      'test-file',
      defaultsTo: 'test/common/app_info_test_case.dart',
      help: 'Lightweight suite used to verify hook reuse.',
    )
    ..addOption(
      'jobs',
      defaultsTo: '1',
      help: 'Test concurrency for the lightweight suite.',
    );
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final resultPath = _resolve(repoRoot, args['result'] as String);
  final before = snapshotHookState(repoRoot);
  final staleBefore = staleHookInputs(repoRoot);
  final argumentsList = <String>[
    'test',
    '--no-pub',
    '-j',
    args['jobs'] as String,
    args['test-file'] as String,
  ];
  final stopwatch = Stopwatch()..start();
  ProcessResultLike result;
  try {
    result = await _runStreamingProcess(
      args['flutter'] as String,
      argumentsList,
      workingDirectory: repoRoot,
    );
  } on Object catch (error) {
    stopwatch.stop();
    _writeJson(resultPath, <String, Object?>{
      'exit_code': 1,
      'passed': false,
      'rebuilt': false,
      'changed_records': const <String>[],
      'stale_inputs': staleBefore,
      'duration_ms': stopwatch.elapsedMilliseconds,
      'error': '$error',
    });
    stderr.writeln('Could not run native reuse check: $error');
    exit(1);
  }
  stopwatch.stop();
  final after = snapshotHookState(repoRoot);
  final changed = changedHookRecords(before, after);
  final staleAfter = staleHookInputs(repoRoot);
  final rebuilt = changed.isNotEmpty;
  final payload = <String, Object?>{
    'exit_code': result.exitCode,
    'passed': result.exitCode == 0,
    'rebuilt': rebuilt,
    'changed_records': changed,
    'stale_inputs': (<String>{...staleBefore, ...staleAfter}.toList()..sort()),
    'duration_ms': stopwatch.elapsedMilliseconds,
  };
  _writeJson(resultPath, payload);
  if (result.exitCode != 0) {
    stderr.writeln('Native reuse check test invocation failed.');
    exit(1);
  }
  if (rebuilt) {
    stdout.writeln(
      'Native hook rebuild detected (${changed.length} record(s) changed).',
    );
    exit(3);
  }
  stdout.writeln('Native hook cache reused without recompilation.');
  exit(0);
}

class ProcessResultLike {
  const new({required this.exitCode, required this.output});

  final int exitCode;
  final String output;
}

Future<ProcessResultLike> _runStreamingProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
  );
  final output = StringBuffer();
  Future<void> pump(Stream<List<int>> stream, IOSink sink) async {
    await for (final chunk in stream.transform(utf8.decoder)) {
      sink.write(chunk);
      output.write(chunk);
    }
  }

  final stdoutDone = pump(process.stdout, stdout);
  final stderrDone = pump(process.stderr, stderr);
  final exitCode = await process.exitCode;
  await Future.wait(<Future<void>>[stdoutDone, stderrDone]);
  return ProcessResultLike(exitCode: exitCode, output: output.toString());
}

void _runTimingRecordAnalysis(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'summary',
      defaultsTo: 'coverage/test-timing-summary.json',
      help: 'Timing summary JSON written by run-full-suite.',
    )
    ..addOption(
      'markdown',
      defaultsTo: 'coverage/test-timing-summary.md',
      help: 'Timing summary markdown to re-render.',
    )
    ..addOption('duration-ms', help: 'Report analysis time in milliseconds.');
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final durationMs = int.tryParse(args['duration-ms'] as String? ?? '');
  if (durationMs == null || durationMs < 0) {
    stderr.writeln(
      'timing-record-analysis requires a non-negative --duration-ms.',
    );
    exit(64);
  }
  final summaryPath = _resolve(repoRoot, args['summary'] as String);
  final markdownPath = _resolve(repoRoot, args['markdown'] as String);
  final file = File(summaryPath);
  if (!file.existsSync()) {
    stderr.writeln(
      '::warning::Test timing summary not found; report analysis duration '
      'was not recorded.',
    );
    return;
  }
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('timing summary is not a JSON object');
    }
    final updated = withReportAnalysisMs(decoded, durationMs);
    _writeJson(summaryPath, updated);
    final markdownFile = File(markdownPath);
    markdownFile.parent.createSync(recursive: true);
    markdownFile.writeAsStringSync(renderTimingSummaryMarkdown(updated));
    stdout.writeln('Recorded report analysis duration: $durationMs ms');
  } on Object catch (error) {
    stderr.writeln('::warning::Could not update test timing summary: $error');
  }
}

void _runTimingTrend(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addMultiOption(
      'input',
      help: 'Timing summary JSON file or directory; repeatable.',
    )
    ..addOption(
      'json-output',
      help: 'Write the machine-readable trend report to this path.',
    )
    ..addFlag(
      'json',
      negatable: false,
      help: 'Print the JSON report to stdout instead of markdown.',
    );
  final args = parser.parse(arguments);
  final repoRoot = _repoRoot(args);
  final rawInputs = args['input'] as List<String>;
  final inputs = rawInputs.isEmpty
      ? <String>[_resolve(repoRoot, 'coverage/timing-summaries')]
      : rawInputs
            .map((value) => _resolve(repoRoot, value))
            .toList(growable: false);
  final existing = inputs
      .where(
        (value) =>
            FileSystemEntity.typeSync(value) != FileSystemEntityType.notFound,
      )
      .toList(growable: false);
  if (existing.isEmpty) {
    stderr.writeln('No timing summary files or directories found.');
    exit(2);
  }
  final loaded = loadTimingTrendInput(existing);
  final report = buildTimingTrendReport(
    loaded.summaries,
    inputIssues: loaded.issueCounts,
  );
  final jsonOutput = args['json-output'] as String?;
  if (jsonOutput != null && jsonOutput.isNotEmpty) {
    _writeJson(_resolve(repoRoot, jsonOutput), report);
  }
  if (args['json'] as bool) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } else {
    stdout.write(renderTimingTrendMarkdown(report));
  }
}

void _writeTimingSummaryFiles({
  required String repoRoot,
  required String summaryPath,
  required String markdownPath,
  required Map<String, String> environment,
  required int? concurrency,
  required int budgetSeconds,
  required int durationMs,
  required int exitCode,
  required String? randomSeed,
  required List<String> changedRecords,
  required List<String> staleInputs,
  required ReporterTiming reporter,
  required List<String> extraReasons,
  required List<String> coverageParameters,
}) {
  try {
    final snapshot = collectTimingEnvironment(
      repoRoot: repoRoot,
      environment: environment,
      concurrency: concurrency,
    );
    final caches = buildTimingCaches(
      repoRoot: repoRoot,
      environment: environment,
      nativeRebuildDetected: changedRecords.isNotEmpty,
      changedNativeRecords: changedRecords,
      staleInputs: staleInputs,
    );
    final summary = buildTestTimingSummary(
      generatedAt: DateTime.now().toUtc().toIso8601String(),
      identity: snapshot.identity,
      resources: snapshot.resources,
      caches: caches,
      durationMs: durationMs,
      budgetSeconds: budgetSeconds,
      exitCode: exitCode,
      randomSeed: randomSeed,
      reporter: reporter,
      extraReasons: extraReasons,
      anchorLibraries: countAnchorLibraries(repoRoot),
      reportAnalysisMs: null,
      coverageParameters: coverageParameters,
    );
    _writeJson(summaryPath, summary);
    final markdownFile = File(markdownPath);
    markdownFile.parent.createSync(recursive: true);
    markdownFile.writeAsStringSync(renderTimingSummaryMarkdown(summary));
  } on Object catch (error) {
    stderr.writeln('::warning::Could not write test timing summary: $error');
  }
}

void _deleteDirectoryIfExists(Directory? directory) {
  if (directory == null) {
    return;
  }
  try {
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  } on Object {
    // Best-effort cleanup of the per-run raw event directory.
  }
}

void _writeJson(String path, Map<String, Object?> payload) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
  );
}

String _gitHeadSha(String repoRoot) {
  final result = Process.runSync('git', <String>[
    'rev-parse',
    'HEAD',
  ], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    return '';
  }
  return (result.stdout as String).trim();
}

void _deleteIfExists(String path) {
  final file = File(path);
  if (file.existsSync()) {
    file.deleteSync();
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
  anchor              Generate the temporary test/.coverage_all_files_test.dart anchor.
  report              Filter coverage/lcov.info, evaluate thresholds and write manifest.
  unavailable         Write a failure summary when no valid report exists.
  run-full-suite      Run the timed full suite with monotonic timing and hook snapshots.
  judge-duration      Check the recorded full-suite duration against the budget.
  verify-artifact     Validate a coverage artifact manifest and filtered LCOV.
  verify-sonar-inputs Validate Dart and Cloudflare LCOV inputs before Sonar.
  finalize-gate       Aggregate stage results and apply the final gate verdict.
  changed-tests       Select and rerun changed test files for flake detection.
  native-verify       Validate the pinned Xiph prebuild installation.
  native-reuse        Verify the native hook cache is reused without recompilation.
  timing-record-analysis
                      Record outside-window report analysis time in the timing summary.
  timing-trend        Read timing summaries and render the trend report.
''');
}
