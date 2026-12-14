import 'dart:math' as math;

import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:yaml/yaml.dart';

/// Repository-wide complexity ceilings
/// (docs/design/quality_gates_strict.md §4).
class AggregatePolicy {
  new({
    required this.maxAvgCyclomatic,
    required this.maxP95Cyclomatic,
    required this.maxP99Cyclomatic,
    required this.maxAvgCognitive,
    required this.maxModuleAvgCyclomatic,
  });

  factory parse(YamlMap? yaml) {
    return AggregatePolicy(
      maxAvgCyclomatic:
          (yaml?['max_avg_cyclomatic'] as num?)?.toDouble() ?? 2.5,
      maxP95Cyclomatic: (yaml?['max_p95_cyclomatic'] as num?)?.toInt() ?? 6,
      maxP99Cyclomatic: (yaml?['max_p99_cyclomatic'] as num?)?.toInt() ?? 10,
      maxAvgCognitive: (yaml?['max_avg_cognitive'] as num?)?.toDouble() ?? 3.0,
      maxModuleAvgCyclomatic:
          (yaml?['max_module_avg_cyclomatic'] as num?)?.toDouble() ?? 3.0,
    );
  }

  final double maxAvgCyclomatic;
  final int maxP95Cyclomatic;
  final int maxP99Cyclomatic;
  final double maxAvgCognitive;
  final double maxModuleAvgCyclomatic;
}

/// Enforces the aggregate ceilings over every measured function.
StaticCheckResult checkAggregates({
  required List<FunctionMetrics> functions,
  required AggregatePolicy policy,
  ComplexityPolicy? perFunctionPolicy,
  int ledgerEntries = 0,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];
  final perModule = <String, List<FunctionMetrics>>{};
  for (final function in functions) {
    perModule.putIfAbsent(_moduleOf(function.file), () => []).add(function);
  }

  if (ledgerEntries != 0) {
    findings.add(
      StaticFinding(
        check: 'aggregates',
        file: 'lib',
        message:
            'Complexity ledger has $ledgerEntries entr'
            '${ledgerEntries == 1 ? 'y' : 'ies'}; the strict policy requires '
            'an empty ledger.',
      ),
    );
  }

  if (perFunctionPolicy != null && functions.isNotEmpty) {
    final offenders = functions
        .where((function) => function.exceeds(perFunctionPolicy))
        .length;
    if (offenders != 0) {
      findings.add(
        StaticFinding(
          check: 'aggregates',
          file: 'lib',
          message:
              '$offenders of ${functions.length} functions exceed the '
              'per-function ceilings; the strict policy requires 0.',
        ),
      );
    }
  }

  final cyclomatics = [for (final fn in functions) fn.cyclomatic]..sort();
  if (cyclomatics.isEmpty) {
    return StaticCheckResult(name: 'Aggregate complexity', findings: const []);
  }

  final avgCyclomatic = _avg([for (final fn in functions) fn.cyclomatic]);
  final avgCognitive = _avg([for (final fn in functions) fn.cognitive]);
  final p95 = _percentile(cyclomatics, 95);
  final p99 = _percentile(cyclomatics, 99);

  if (avgCyclomatic > policy.maxAvgCyclomatic) {
    findings.add(
      StaticFinding(
        check: 'aggregates',
        file: 'lib',
        message:
            'Average cyclomatic complexity '
            '${avgCyclomatic.toStringAsFixed(2)} > '
            '${policy.maxAvgCyclomatic.toStringAsFixed(2)}.',
      ),
    );
  }
  if (p95 > policy.maxP95Cyclomatic) {
    findings.add(
      StaticFinding(
        check: 'aggregates',
        file: 'lib',
        message: 'P95 cyclomatic complexity $p95 > ${policy.maxP95Cyclomatic}.',
      ),
    );
  }
  if (p99 > policy.maxP99Cyclomatic) {
    findings.add(
      StaticFinding(
        check: 'aggregates',
        file: 'lib',
        message: 'P99 cyclomatic complexity $p99 > ${policy.maxP99Cyclomatic}.',
      ),
    );
  }
  if (avgCognitive > policy.maxAvgCognitive) {
    findings.add(
      StaticFinding(
        check: 'aggregates',
        file: 'lib',
        message:
            'Average cognitive complexity '
            '${avgCognitive.toStringAsFixed(2)} > '
            '${policy.maxAvgCognitive.toStringAsFixed(2)}.',
      ),
    );
  }

  final moduleNames = perModule.keys.toList()..sort();
  for (final module in moduleNames) {
    final moduleAvg = _avg([
      for (final fn in perModule[module]!) fn.cyclomatic,
    ]);
    if (moduleAvg <= policy.maxModuleAvgCyclomatic) {
      continue;
    }
    findings.add(
      StaticFinding(
        check: 'aggregates',
        file: module,
        message:
            'Module average cyclomatic complexity '
            '${moduleAvg.toStringAsFixed(2)} > '
            '${policy.maxModuleAvgCyclomatic.toStringAsFixed(2)}.',
      ),
    );
  }

  notes.add(
    'Aggregate complexity: avg CC ${avgCyclomatic.toStringAsFixed(2)}, '
    'P95 $p95, P99 $p99, avg cognitive '
    '${avgCognitive.toStringAsFixed(2)} across ${functions.length} functions.',
  );

  return StaticCheckResult(
    name: 'Aggregate complexity',
    findings: findings,
    notes: notes,
    counts: {
      'functions': functions.length,
      'p95Cyclomatic': p95,
      'p99Cyclomatic': p99,
    },
  );
}

String _moduleOf(String path) {
  if (!path.startsWith('lib/')) {
    return path;
  }
  final rest = path.substring(4);
  final slash = rest.indexOf('/');
  return slash == -1 ? 'lib/' : 'lib/${rest.substring(0, slash)}/';
}

double _avg(List<int> values) =>
    values.isEmpty ? 0 : values.reduce((a, b) => a + b) / values.length;

/// Nearest-rank percentile over a sorted ascending list.
int _percentile(List<int> sorted, int percent) {
  if (sorted.isEmpty) {
    return 0;
  }
  final rank = ((percent / 100) * sorted.length).ceil() - 1;
  return sorted[math.min(math.max(rank, 0), sorted.length - 1)];
}
