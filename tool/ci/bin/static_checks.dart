import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/architecture.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/cycles.dart';
import 'package:ssb_ci/src/static/dead_files.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/ignores.dart';
import 'package:ssb_ci/src/static/quality_report.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// Entry point for the high-level static checks that do not fit a lint rule:
/// layering, import cycles, complexity, dead files and `// ignore` governance
/// (docs/design/ci_coverage_and_static_analysis_design.md §2.3).
void main(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption(
      'config',
      defaultsTo: 'tool/ci/static_checks.yaml',
      help: 'Policy file, relative to the repository root.',
    )
    ..addOption(
      'report-dir',
      defaultsTo: 'quality/report',
      help: 'Where summary.md, metrics.json and index.html are written.',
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

  final excludes = parseStrings(config['exclude']);
  final index = RepoIndex.load(
    repoRoot: repoRoot,
    roots: const <String>['lib', 'test', 'tool'],
    excludePatterns: excludes,
  );

  final architecture = config['architecture'] as YamlMap;
  final cycles = config['cycles'] as YamlMap? ?? YamlMap();
  final complexity = config['complexity'] as YamlMap;
  final deadFiles = config['dead_files'] as YamlMap? ?? YamlMap();
  final ignores = config['ignores'] as YamlMap;

  final architecturePolicy = ArchitecturePolicy.parse(architecture);
  final allowedCycles = [
    for (final entry in (cycles['allowed'] as YamlList?) ?? YamlList())
      parseStrings(entry),
  ];
  final complexityScope = parseGlobs(complexity['paths']);
  final complexityPolicy = ComplexityPolicy.parse(complexity);
  final allFunctions = <FunctionMetrics>[];

  final results = <StaticCheckResult>[
    checkArchitecture(index: index, policy: architecturePolicy),
    checkCycles(index: index, allowed: allowedCycles),
    checkComplexity(
      index: index,
      scope: complexityScope,
      policy: complexityPolicy,
      onMeasured: allFunctions.add,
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
      sensitiveRules: parseStrings(ignores['sensitive_rules']),
    ),
  ];

  if (args['print-baseline'] as bool) {
    final offenders = allFunctions
        .where((metrics) => metrics.exceeds(complexityPolicy))
        .toList();
    _printBaselineRows(complexityPolicy, offenders);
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

void _printBaselineRows(
  ComplexityPolicy policy,
  List<FunctionMetrics> offenders,
) {
  final sorted = [...offenders]
    ..sort((a, b) => '${a.file}|${a.name}'.compareTo('${b.file}|${b.name}'));
  stdout
    ..writeln('# `complexity.baseline` rows for the current offenders:')
    ..writeln('baseline:');
  for (final metrics in sorted) {
    final recorded = policy.baseline['${metrics.file}|${metrics.name}'];
    final cyclomatic = _max(metrics.cyclomatic, recorded?.cyclomatic ?? 0);
    final nesting = _max(metrics.nesting, recorded?.nesting ?? 0);
    final lines = _max(metrics.lines, recorded?.lines ?? 0);
    stdout
      ..writeln('  - file: ${metrics.file}')
      ..writeln('    name: ${metrics.name}')
      ..writeln('    cyclomatic: $cyclomatic')
      ..writeln('    nesting: $nesting')
      ..writeln('    lines: $lines');
  }
}

int _max(int a, int b) => a > b ? a : b;

String _resolve(String repoRoot, String path) =>
    p.isAbsolute(path) ? path : p.join(repoRoot, path);
