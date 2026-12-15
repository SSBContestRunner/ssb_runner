import 'dart:convert';
import 'dart:io';

import 'package:ssb_ci/src/static/findings.dart';
import 'package:yaml/yaml.dart';

/// Ratchet guard: once the committed policy is in strict mode, a later change
/// may not add exceptions or relax any threshold
/// (docs/design/quality_gates_strict.md §11, §14).
StaticCheckResult checkRatchet({
  required String repoRoot,
  required String baseRef,
  required String staticConfigPath,
  required String coverageConfigPath,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];

  final baseStatic = _load(repoRoot, baseRef, staticConfigPath);
  final baseCoverage = _load(repoRoot, baseRef, coverageConfigPath);
  if (baseStatic == null || baseCoverage == null) {
    notes.add(
      'Ratchet guard: `$baseRef` has no readable policy file; skipped.',
    );
    return StaticCheckResult(
      name: 'Ratchet guard',
      findings: findings,
      notes: notes,
    );
  }

  if (!_isStrictStatic(baseStatic) || !_isStrictCoverage(baseCoverage)) {
    notes.add(
      'Ratchet guard: `$baseRef` predates the strict policy, so this change '
      'is the one that introduces it.',
    );
    return StaticCheckResult(
      name: 'Ratchet guard',
      findings: findings,
      notes: notes,
    );
  }

  final currentStatic = _load(repoRoot, 'HEAD', staticConfigPath);
  final currentCoverage = _load(repoRoot, 'HEAD', coverageConfigPath);
  if (currentStatic == null || currentCoverage == null) {
    notes.add('Ratchet guard: current policy file is missing; skipped.');
    return StaticCheckResult(
      name: 'Ratchet guard',
      findings: findings,
      notes: notes,
    );
  }

  _compareExceptionLists(
    base: baseStatic,
    current: currentStatic,
    file: staticConfigPath,
    findings: findings,
    path: const ['architecture', 'allow'],
  );
  _compareExceptionLists(
    base: baseStatic,
    current: currentStatic,
    file: staticConfigPath,
    findings: findings,
    path: const ['cycles', 'allowed'],
  );
  for (final key in const ['frozen', 'baseline']) {
    _compareExceptionLists(
      base: baseStatic,
      current: currentStatic,
      file: staticConfigPath,
      findings: findings,
      path: ['complexity', key],
    );
    _compareExceptionLists(
      base: baseStatic,
      current: currentStatic,
      file: staticConfigPath,
      findings: findings,
      path: ['file_metrics', key],
    );
  }
  _compareExceptionLists(
    base: baseStatic,
    current: currentStatic,
    file: staticConfigPath,
    findings: findings,
    path: const ['ignores', 'frozen'],
  );

  for (final section in const ['complexity', 'file_metrics']) {
    _compareMaxThresholds(
      base: baseStatic.nodes[section],
      current: currentStatic.nodes[section],
      file: staticConfigPath,
      section: section,
      findings: findings,
    );
  }

  _compareMinPercent(
    base: baseCoverage,
    current: currentCoverage,
    file: coverageConfigPath,
    findings: findings,
  );

  if (currentCoverage['mode'] != 'enforce') {
    findings.add(
      StaticFinding(
        check: 'ratchet',
        file: coverageConfigPath,
        message: 'Coverage mode may not drop below `enforce`.',
      ),
    );
  }

  return StaticCheckResult(
    name: 'Ratchet guard',
    findings: findings,
    notes: notes,
  );
}

void _compareExceptionLists({
  required YamlMap base,
  required YamlMap current,
  required String file,
  required List<StaticFinding> findings,
  required List<String> path,
}) {
  final baseList = _listAt(base, path);
  final currentList = _listAt(current, path);
  final baseKeys = {for (final entry in baseList) _canonical(entry)};
  for (final entry in currentList) {
    if (baseKeys.contains(_canonical(entry))) {
      continue;
    }
    findings.add(
      StaticFinding(
        check: 'ratchet',
        file: file,
        message:
            '`${path.join('.')}` gained a new exception '
            '(`${_canonical(entry)}`). The strict policy may only shrink.',
      ),
    );
  }
}

void _compareMaxThresholds({
  required YamlNode? base,
  required YamlNode? current,
  required String file,
  required String section,
  required List<StaticFinding> findings,
}) {
  if (base is! YamlMap || current is! YamlMap) {
    return;
  }
  for (final entry in base.entries) {
    final key = entry.key as String;
    if (!key.startsWith('max_')) {
      continue;
    }
    final baseValue = (entry.value as num?)?.toDouble();
    final currentValue = (current[key] as num?)?.toDouble();
    if (baseValue == null || currentValue == null) {
      continue;
    }
    if (currentValue > baseValue) {
      findings.add(
        StaticFinding(
          check: 'ratchet',
          file: file,
          message:
              '`$section.$key` was raised from $baseValue to $currentValue.',
        ),
      );
    }
  }
}

void _compareMinPercent({
  required YamlMap base,
  required YamlMap current,
  required String file,
  required List<StaticFinding> findings,
}) {
  final baseValues = _minPercents(base);
  final currentValues = _minPercents(current);
  for (final entry in baseValues.entries) {
    final currentValue = currentValues[entry.key];
    if (currentValue == null || currentValue >= entry.value) {
      continue;
    }
    findings.add(
      StaticFinding(
        check: 'ratchet',
        file: file,
        message:
            'Coverage floor `${entry.key}` was lowered from '
            '${entry.value} to $currentValue.',
      ),
    );
  }
}

Map<String, double> _minPercents(YamlMap yaml) {
  final values = <String, double>{};
  void visit(YamlNode node, String path) {
    if (node is YamlMap) {
      // `nodes` keeps the values as [YamlNode]s; the map's own `[]` unwraps
      // scalars to plain Dart values.
      for (final entry in node.nodes.entries) {
        final key = '${(entry.key as YamlNode).value}';
        final childPath = path.isEmpty ? key : '$path.$key';
        final value = entry.value;
        if (key == 'min_percent' && value is YamlScalar && value.value is num) {
          values[path] = (value.value as num).toDouble();
        } else {
          visit(value, childPath);
        }
      }
    } else if (node is YamlList) {
      for (var index = 0; index < node.nodes.length; index++) {
        visit(node.nodes[index], '$path[$index]');
      }
    }
  }

  visit(yaml, '');
  return values;
}

bool _isStrictStatic(YamlMap yaml) {
  final complexity = yaml['complexity'];
  final architecture = yaml['architecture'];
  final cycles = yaml['cycles'];
  if (complexity is! YamlMap ||
      architecture is! YamlMap ||
      cycles is! YamlMap) {
    return false;
  }
  final maxCyclomatic = (complexity['max_cyclomatic'] as num?)?.toInt() ?? 999;
  final frozen = _listAt(yaml, const ['complexity', 'frozen']);
  final baseline = _listAt(yaml, const ['complexity', 'baseline']);
  return maxCyclomatic <= 10 &&
      frozen.isEmpty &&
      baseline.isEmpty &&
      _listAt(yaml, const ['architecture', 'allow']).isEmpty &&
      _listAt(yaml, const ['cycles', 'allowed']).isEmpty;
}

bool _isStrictCoverage(YamlMap yaml) => yaml['mode'] == 'enforce';

List<YamlNode> _listAt(YamlMap yaml, List<String> path) {
  YamlNode? node = yaml;
  for (final segment in path) {
    if (node is! YamlMap) {
      return const [];
    }
    node = node.nodes[segment];
  }
  if (node is! YamlList) {
    return const [];
  }
  return node.nodes;
}

String _canonical(YamlNode node) => jsonEncode(_plain(node));

Object? _plain(Object? node) {
  if (node is YamlMap) {
    return {
      for (final entry in node.nodes.entries)
        '${(entry.key as YamlNode).value}': _plain(entry.value),
    };
  }
  if (node is YamlList) {
    return [for (final child in node.nodes) _plain(child)];
  }
  if (node is YamlScalar) {
    return node.value;
  }
  return node;
}

YamlMap? _load(String repoRoot, String ref, String path) {
  final result = Process.runSync('git', <String>[
    'show',
    '$ref:$path',
  ], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    return null;
  }
  final parsed = loadYaml(result.stdout as String);
  return parsed is YamlMap ? parsed : null;
}
