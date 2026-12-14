import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

/// Builds a throwaway repository so the static checks can be exercised on
/// small, purpose-built sources.
Future<RepoIndex> indexFor(Map<String, String> files) async {
  final dir = await Directory.systemTemp.createTemp('ssb_ci_test_');
  File(p.join(dir.path, 'pubspec.yaml'))
    ..createSync(recursive: true)
    ..writeAsStringSync('name: app\n');
  files.forEach((path, content) {
    final file = File(p.join(dir.path, path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  });
  return RepoIndex.load(
    repoRoot: dir.path,
    roots: const ['lib', 'test'],
    excludePatterns: const [],
  );
}

/// The metrics of one measured function.
FunctionMetrics metricsOf(
  RepoIndex index,
  String file,
  String name,
  ComplexityPolicy policy,
) {
  final functions = <FunctionMetrics>[];
  checkComplexity(
    index: index,
    scope: [Glob('**')],
    policy: policy,
    onMeasured: functions.add,
  );
  return functions.firstWhere(
    (metrics) => metrics.file == file && metrics.name == name,
  );
}

/// A policy with every strict dimension enabled.
ComplexityPolicy strictPolicy() => ComplexityPolicy(
  maxCyclomatic: 10,
  maxCognitive: 10,
  maxNesting: 3,
  maxLines: 50,
  maxWidgetBuildLines: 80,
  maxParams: 4,
  maxBooleanOps: 3,
  maxSwitchCases: 8,
  maxReturns: 5,
  enforceGuardClauses: true,
  baseline: const {},
);
