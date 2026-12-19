import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/aggregates.dart';
import 'package:ssb_ci/src/static/architecture.dart';
import 'package:ssb_ci/src/static/ci_workflow.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/cycles.dart';
import 'package:ssb_ci/src/static/dead_files.dart';
import 'package:ssb_ci/src/static/file_metrics.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/hygiene.dart';
import 'package:ssb_ci/src/static/ignores.dart';
import 'package:ssb_ci/src/static/independent_packages.dart';
import 'package:ssb_ci/src/static/public_api.dart';
import 'package:ssb_ci/src/static/quality_report.dart';
import 'package:ssb_ci/src/static/ratchet_guard.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:ssb_ci/src/static/test_quality.dart';
import 'package:yaml/yaml.dart';

/// Entry point for the high-level static checks that do not fit a lint rule:
/// layering, import cycles, complexity, file metrics, public API, dead files,
/// ignore governance, hygiene and test quality
/// (docs/design/quality_gates_strict.md).
void main(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'config',
      defaultsTo: 'tool/ci/static_checks.yaml',
      help: 'Policy file, relative to the repository root.',
    )
    ..addOption(
      'coverage-config',
      defaultsTo: 'tool/ci/coverage_thresholds.yaml',
      help: 'Coverage policy used by the ratchet guard.',
    )
    ..addOption(
      'report-dir',
      defaultsTo: 'quality/report',
      help: 'Where summary.md, metrics.json and index.html are written.',
    )
    ..addOption(
      'base-ref',
      help: 'PR base revision for the ratchet guard and stable API.',
    )
    ..addOption(
      'as-of',
      help: 'Fixed date (YYYY-MM-DD) for deterministic expiry tests.',
    )
    ..addFlag(
      'print-baseline',
      negatable: false,
      help: 'Print `complexity.baseline` rows for the current offenders.',
    );

  final args = parser.parse(arguments);
  final repoRoot = p.normalize(p.absolute(args['repo'] as String));
  final configFile = File(_resolve(repoRoot, args['config'] as String));
  if (!configFile.existsSync()) {
    stderr.writeln('Policy file not found: ${configFile.path}');
    exit(66);
  }
  final config = loadYaml(configFile.readAsStringSync()) as YamlMap;
  final asOf =
      DateTime.tryParse((args['as-of'] as String?) ?? '') ??
      DateTime.now().toUtc();
  final maxExceptionDays =
      ((config['policy'] as YamlMap?)?['max_exception_days'] as num?)
          ?.toInt() ??
      90;

  final excludes = parseStrings(config['exclude']);
  final index = RepoIndex.load(
    repoRoot: repoRoot,
    roots: const <String>['lib', 'test', 'tool'],
    excludePatterns: excludes,
  );

  final architecture = config['architecture'] as YamlMap;
  final cycles = config['cycles'] as YamlMap? ?? YamlMap();
  final complexity = config['complexity'] as YamlMap;
  final fileMetricsConfig = config['file_metrics'] as YamlMap? ?? YamlMap();
  final deadFiles = config['dead_files'] as YamlMap? ?? YamlMap();
  final ignores = config['ignores'] as YamlMap;
  final hygiene = config['hygiene'] as YamlMap? ?? YamlMap();
  final testQuality = config['test_quality'] as YamlMap? ?? YamlMap();

  final architecturePolicy = ArchitecturePolicy.parse(architecture);
  final allowedCycles = [
    for (final entry in (cycles['allowed'] as YamlList?) ?? YamlList())
      parseStrings(entry),
  ];
  final complexityScope = parseGlobs(complexity['paths']);
  final complexityPolicy = ComplexityPolicy.parse(complexity);
  final aggregatePolicy = AggregatePolicy.parse(
    complexity['aggregates'] as YamlMap?,
  );
  final fileMetricsPolicy = FileMetricsPolicy.parse(fileMetricsConfig);
  final ignoresPolicy = IgnoresPolicy.parse(ignores);
  final allFunctions = <FunctionMetrics>[];
  final allFiles = <FileMetrics>[];
  final baseRef = args['base-ref'] as String?;

  final results = <StaticCheckResult>[
    checkArchitecture(
      index: index,
      policy: architecturePolicy,
      asOf: asOf,
      maxExceptionDays: maxExceptionDays,
    ),
    checkCycles(index: index, allowed: allowedCycles),
    checkComplexity(
      index: index,
      scope: complexityScope,
      policy: complexityPolicy,
      onMeasured: allFunctions.add,
    ),
    if (complexity['aggregates'] != null)
      checkAggregates(
        functions: allFunctions,
        policy: aggregatePolicy,
        perFunctionPolicy: complexityPolicy,
        ledgerEntries: complexityPolicy.baseline.length,
      ),
    checkFileMetrics(
      index: index,
      scope: parseGlobs(fileMetricsConfig['paths']),
      policy: fileMetricsPolicy,
      onMeasured: allFiles.add,
    ),
    checkPublicApi(
      index: index,
      scope: parseGlobs(fileMetricsConfig['paths']),
      policy: PublicApiPolicy(
        minUsagePercent: fileMetricsPolicy.minPublicSymbolUsagePercent,
        stableFaninThreshold: fileMetricsPolicy.stableFaninThreshold,
      ),
      baseRef: baseRef,
    ),
    checkDeadFiles(
      index: index,
      entries: parseStrings(deadFiles['entries']),
      scope: parseGlobs(deadFiles['scope']),
      exclude: parseGlobs(deadFiles['exclude']),
    ),
    checkIgnores(
      index: index,
      scope: parseGlobs(ignores['paths']),
      generated: parseGlobs(ignores['generated']),
      policy: ignoresPolicy,
    ),
    checkHygiene(
      index: index,
      scope: parseGlobs(hygiene['paths']),
      policy: HygienePolicy(
        requireTodoIssue: (hygiene['require_todo_issue'] as bool?) ?? true,
        banCommentedOutCode:
            (hygiene['ban_commented_out_code'] as bool?) ?? true,
        banPositionalBoolParams:
            (hygiene['ban_positional_bool_params'] as bool?) ?? true,
        banExplicitDynamic: (hygiene['ban_explicit_dynamic'] as bool?) ?? true,
        banMirrors: (hygiene['ban_mirrors'] as bool?) ?? true,
      ),
    ),
    checkTestQuality(
      index: index,
      scope: parseGlobs(testQuality['paths']),
      policy: TestQualityPolicy(
        minAssertionRatio:
            (testQuality['min_assertion_ratio'] as num?)?.toDouble() ?? 1.5,
        requireAssertionPerTest:
            (testQuality['require_assertion_per_test'] as bool?) ?? true,
        logAssertionExemptions: parseGlobs(
          testQuality['ban_internal_log_assertions_outside'],
        ),
      ),
    ),
    checkIndependentPackages(repoRoot: repoRoot),
    checkCiWorkflow(repoRoot: repoRoot),
  ];

  if (baseRef != null && baseRef.isNotEmpty) {
    results.add(
      checkRatchet(
        repoRoot: repoRoot,
        baseRef: baseRef,
        staticConfigPath: args['config'] as String,
        coverageConfigPath: args['coverage-config'] as String,
      ),
    );
  }

  if (args['print-baseline'] as bool) {
    final offenders = allFunctions
        .where((metrics) => metrics.exceeds(complexityPolicy))
        .toList();
    _printBaselineRows(offenders);
    return;
  }

  final report = buildQualityReport(
    index: index,
    complexityScope: complexityScope,
    functions: allFunctions,
    complexityPolicy: complexityPolicy,
    architecturePolicy: architecturePolicy,
    allowedCycles: allowedCycles,
    results: results,
  );
  final summary = renderQualitySummaryMarkdown(report);
  final reportDir = _resolve(repoRoot, args['report-dir'] as String);
  Directory(reportDir).createSync(recursive: true);
  File(p.join(reportDir, 'summary.md')).writeAsStringSync(summary);
  File(p.join(reportDir, 'metrics.json'))
      .writeAsStringSync(renderQualityMetricsJson(report));
  File(p.join(reportDir, 'index.html'))
      .writeAsStringSync(renderQualityDashboardHtml(report));

  for (final result in results) {
    for (final finding in result.findings) {
      stdout.writeln(finding.annotation);
    }
  }

  final stepSummary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (stepSummary != null && stepSummary.isNotEmpty) {
    File(stepSummary).writeAsStringSync(summary, mode: FileMode.append);
  }

  stdout.writeln(summary);

  final failed = results.where((result) => !result.passed).toList();
  if (failed.isNotEmpty) {
    stderr.writeln(
      'Static checks failed: ${failed.map((result) => result.name).join(', ')}',
    );
    exit(1);
  }
}

void _printBaselineRows(List<FunctionMetrics> offenders) {
  final sorted = [...offenders]
    ..sort((a, b) => '${a.file}|${a.name}'.compareTo('${b.file}|${b.name}'));
  stdout
    ..writeln('# `complexity.baseline` rows for the current offenders:')
    ..writeln('baseline:');
  for (final metrics in sorted) {
    stdout
      ..writeln('  - file: ${metrics.file}')
      ..writeln('    name: ${metrics.name}')
      ..writeln('    cyclomatic: ${metrics.cyclomatic}')
      ..writeln('    cognitive: ${metrics.cognitive}')
      ..writeln('    nesting: ${metrics.nesting}')
      ..writeln('    lines: ${metrics.lines}')
      ..writeln('    params: ${metrics.params}')
      ..writeln('    boolean_ops: ${metrics.booleanOps}')
      ..writeln('    switch_cases: ${metrics.switchCases}')
      ..writeln('    returns: ${metrics.returnPoints}');
  }
}

String _resolve(String repoRoot, String path) =>
    p.isAbsolute(path) ? path : p.join(repoRoot, path);
