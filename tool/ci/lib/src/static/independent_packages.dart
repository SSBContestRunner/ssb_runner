import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/tool_packages.dart';
import 'package:yaml/yaml.dart';

const String _analysisOptionsPath = 'analysis_options.yaml';
const String _staticAnalysisActionPath =
    '.github/actions/run-static-analysis/action.yml';
const String _securityWorkflowPath = '.github/workflows/security.yml';

/// Ensures every independent `tool/**` Dart package is registered consistently.
///
/// Adding an independent package requires touching four places: the root
/// analyzer exclude list, the CI analyze list, the CI test list when the package
/// has tests, and both OSV-Scanner lockfile lists when it has a lockfile
/// (docs/design/ci_preflight_and_static_analysis_hardening_design.md §6).
StaticCheckResult checkIndependentPackages({required String repoRoot}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];
  final packages = discoverToolPackages(repoRoot);
  final analysis = _loadYamlMap(repoRoot, _analysisOptionsPath, findings);
  final action = _loadYamlMap(repoRoot, _staticAnalysisActionPath, findings);
  final security = _loadYamlMap(repoRoot, _securityWorkflowPath, findings);
  final excludes = _analysisExcludes(analysis);
  final analyzedPackages = _stepEnvList(
    action,
    stepId: 'analyze-independent',
    envKey: 'INDEPENDENT_PACKAGES',
  );
  final testedPackages = _stepEnvList(
    action,
    stepId: 'tool-tests',
    envKey: 'TOOL_TEST_PACKAGES',
  );
  final lockfiles = _securityLockfiles(security);

  for (final package in packages) {
    final excludePattern = '$package/**';
    if (!excludes.contains(excludePattern)) {
      findings.add(
        StaticFinding(
          check: 'independent-packages',
          file: _analysisOptionsPath,
          message:
              'Independent package `$package` is not excluded from the root '
              'analyzer. Add "$excludePattern" to `analyzer.exclude`.',
        ),
      );
    }
    if (!analyzedPackages.contains(package)) {
      findings.add(
        StaticFinding(
          check: 'independent-packages',
          file: _staticAnalysisActionPath,
          message:
              'Independent package `$package` is missing from '
              'INDEPENDENT_PACKAGES in the `analyze-independent` step. Add '
              '`$package` so CI runs `dart analyze` on it.',
        ),
      );
    }
    if (Directory(p.join(repoRoot, package, 'test')).existsSync() &&
        !testedPackages.contains(package)) {
      findings.add(
        StaticFinding(
          check: 'independent-packages',
          file: _staticAnalysisActionPath,
          message:
              'Independent package `$package` has a test directory but is '
              'missing from TOOL_TEST_PACKAGES in the `tool-tests` step. Add '
              '`$package` so CI runs `dart test` on it.',
        ),
      );
    }
    final lockfile = '$package/pubspec.lock';
    if (File(p.join(repoRoot, lockfile)).existsSync()) {
      if (!lockfiles.scanArgs.contains(lockfile)) {
        findings.add(
          StaticFinding(
            check: 'independent-packages',
            file: _securityWorkflowPath,
            message:
                'Lockfile `$lockfile` is not scanned by OSV-Scanner. Add '
                '`--lockfile=$lockfile` to the `osv-scanner scan source` '
                'command.',
          ),
        );
      }
      if (!lockfiles.summary.contains(lockfile)) {
        findings.add(
          StaticFinding(
            check: 'independent-packages',
            file: _securityWorkflowPath,
            message:
                'Lockfile `$lockfile` is missing from the `lockfiles` list in '
                'the vulnerability summary step. Add "$lockfile" so the step '
                'summary lists it.',
          ),
        );
      }
    }
  }

  notes.add(
    'Independent packages checked: '
    '${packages.isEmpty ? 'none' : packages.join(', ')}.',
  );
  return StaticCheckResult(
    name: 'Independent packages',
    findings: findings,
    notes: notes,
    counts: {'packages': packages.length},
  );
}

YamlMap? _loadYamlMap(
  String repoRoot,
  String relativePath,
  List<StaticFinding> findings,
) {
  final file = File(p.join(repoRoot, relativePath));
  if (!file.existsSync()) {
    findings.add(
      StaticFinding(
        check: 'independent-packages',
        file: relativePath,
        message: 'Required configuration file is missing.',
      ),
    );
    return null;
  }
  try {
    final parsed = loadYaml(file.readAsStringSync());
    if (parsed is YamlMap) {
      return parsed;
    }
  } on Object catch (error) {
    findings.add(
      StaticFinding(
        check: 'independent-packages',
        file: relativePath,
        message: 'Configuration could not be parsed: $error',
      ),
    );
    return null;
  }
  findings.add(
    StaticFinding(
      check: 'independent-packages',
      file: relativePath,
      message: 'Configuration root is not a mapping.',
    ),
  );
  return null;
}

Set<String> _analysisExcludes(YamlMap? analysis) {
  if (analysis == null) {
    return const <String>{};
  }
  final analyzer = analysis['analyzer'];
  if (analyzer is! YamlMap) {
    return const <String>{};
  }
  final exclude = analyzer['exclude'];
  if (exclude is! YamlList) {
    return const <String>{};
  }
  return {
    for (final entry in exclude)
      if (entry is String) entry,
  };
}

Set<String> _stepEnvList(
  YamlMap? action, {
  required String stepId,
  required String envKey,
}) {
  if (action == null) {
    return const <String>{};
  }
  final steps = _listAt(action, const ['runs', 'steps']);
  for (final step in steps) {
    if (step is! YamlMap || step['id'] != stepId) {
      continue;
    }
    final env = step['env'];
    if (env is! YamlMap) {
      return const <String>{};
    }
    final value = env[envKey];
    if (value is! String) {
      return const <String>{};
    }
    return {
      for (final token in value.split(RegExp(r'\s+')))
        if (token.isNotEmpty) token,
    };
  }
  return const <String>{};
}

({Set<String> scanArgs, Set<String> summary}) _securityLockfiles(
  YamlMap? security,
) {
  final scanArgs = <String>{};
  final summary = <String>{};
  if (security == null) {
    return (scanArgs: scanArgs, summary: summary);
  }
  final steps = _listAt(security, const ['jobs', 'osv-scanner', 'steps']);
  for (final step in steps) {
    if (step is! YamlMap) {
      continue;
    }
    final run = step['run'];
    if (run is! String) {
      continue;
    }
    if (run.contains('osv-scanner scan source')) {
      final pattern = RegExp(r'--lockfile=([^\s\\]+)');
      for (final match in pattern.allMatches(run)) {
        scanArgs.add(match.group(1)!);
      }
    }
    final listStart = run.indexOf('lockfiles = [');
    if (listStart != -1) {
      final listEnd = run.indexOf(']', listStart);
      if (listEnd != -1) {
        final body = run.substring(listStart, listEnd);
        final pattern = RegExp('''["']([^"']+)["']''');
        for (final match in pattern.allMatches(body)) {
          summary.add(match.group(1)!);
        }
      }
    }
  }
  return (scanArgs: scanArgs, summary: summary);
}

YamlList _listAt(YamlMap root, List<String> path) {
  YamlNode? node = root;
  for (final segment in path) {
    if (node is! YamlMap) {
      return YamlList();
    }
    node = node.nodes[segment];
  }
  return node is YamlList ? node : YamlList();
}
