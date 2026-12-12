import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

/// Dead-file detection: every `lib/` file must be reachable from the app entry
/// point, a conditional-import branch, or a test
/// (docs/design/ci_coverage_and_static_analysis_design.md §2.3).
StaticCheckResult checkDeadFiles({
  required RepoIndex index,
  required List<String> entries,
  required List<Glob> scope,
  required List<Glob> exclude,
}) {
  final graph = index.internalGraph;
  final roots = <String>{
    for (final entry in entries)
      if (graph.containsKey(entry)) entry,
    for (final path in index.files.keys)
      if (path.startsWith('test/')) path,
  };

  final reached = <String>{};
  final queue = [...roots];
  while (queue.isNotEmpty) {
    final node = queue.removeLast();
    if (!reached.add(node)) {
      continue;
    }
    for (final target in graph[node] ?? const <String>{}) {
      if (!reached.contains(target)) {
        queue.add(target);
      }
    }
  }

  final findings = <StaticFinding>[];
  final orphans = <String>[];
  for (final path in index.files.keys.toList()..sort()) {
    if (!scope.any((glob) => glob.matches(path))) {
      continue;
    }
    if (exclude.any((glob) => glob.matches(path))) {
      continue;
    }
    if (reached.contains(path)) {
      continue;
    }
    orphans.add(path);
    findings.add(
      StaticFinding(
        check: 'dead-code',
        file: path,
        message:
            'Unreachable file: nothing imports it from `lib/main.dart`, a '
            'conditional-import branch or `test/`. Delete it, or add it to '
            '`entries` in `tool/ci/static_checks.yaml` when it is loaded '
            'dynamically.',
      ),
    );
  }

  return StaticCheckResult(
    name: 'Dead files',
    findings: findings,
    notes: orphans.isEmpty
        ? const <String>[]
        : <String>['${orphans.length} unreachable file(s) under `lib/`.'],
    counts: {
      'files': index.files.length,
      'reachable': reached.length,
      'orphans': orphans.length,
    },
  );
}
