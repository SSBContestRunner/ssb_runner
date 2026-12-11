import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

/// Import-cycle detection over `lib/` (docs/design/ci_coverage_and_static_analysis_design.md
/// §2.3). Every strongly connected component with more than one file is a cycle;
/// cycles listed in [allowed] are historical debt that may never grow.
StaticCheckResult checkCycles({
  required RepoIndex index,
  required List<List<String>> allowed,
}) {
  final graph = index.internalGraph;
  final components = _stronglyConnectedComponents(graph);
  final findings = <StaticFinding>[];
  final notes = <String>[];

  final allowedKeys = {for (final cycle in allowed) _key(cycle)};
  final seen = <String>{};

  for (final component in components) {
    if (component.length < 2) {
      continue;
    }
    final key = _key(component);
    if (allowedKeys.contains(key)) {
      seen.add(key);
      notes.add(
        'Tracked historical cycle (${component.length} files): '
        '`${component.join('`, `')}`',
      );
      continue;
    }
    findings.add(
      StaticFinding(
        check: 'cycles',
        file: component.first,
        message:
            'Import cycle across ${component.length} files: '
            '${component.join(' <-> ')}. Break it by moving the shared type '
            'into a lower layer, or add a reviewed entry to '
            '`tool/ci/static_checks.yaml` if it is pre-existing debt.',
      ),
    );
  }

  for (final cycle in allowed) {
    if (!seen.contains(_key(cycle))) {
      findings.add(
        StaticFinding(
          check: 'cycles',
          file: cycle.first,
          message:
              'Stale cycle entry: these files no longer form a cycle. Remove '
              'the entry from `tool/ci/static_checks.yaml`.',
        ),
      );
    }
  }

  return StaticCheckResult(
    name: 'Import cycles',
    findings: findings,
    notes: notes,
    counts: {'files': graph.length, 'cycles': allowed.length},
  );
}

String _key(List<String> cycle) {
  final sorted = [...cycle]..sort();
  return sorted.join('|');
}

/// Tarjan's algorithm, iterative so a deep graph cannot overflow the stack.
List<List<String>> _stronglyConnectedComponents(
  Map<String, Set<String>> graph,
) {
  final indices = <String, int>{};
  final lowLinks = <String, int>{};
  final onStack = <String>{};
  final stack = <String>[];
  final components = <List<String>>[];
  var nextIndex = 0;

  for (final start in graph.keys) {
    if (indices.containsKey(start)) {
      continue;
    }

    final frame = <(String, Iterator<String>)>[(start, graph[start]!.iterator)];
    indices[start] = nextIndex;
    lowLinks[start] = nextIndex;
    nextIndex++;
    stack.add(start);
    onStack.add(start);

    while (frame.isNotEmpty) {
      final (node, edges) = frame.last;
      if (edges.moveNext()) {
        final target = edges.current;
        if (!indices.containsKey(target)) {
          indices[target] = nextIndex;
          lowLinks[target] = nextIndex;
          nextIndex++;
          stack.add(target);
          onStack.add(target);
          frame.add((target, graph[target]!.iterator));
        } else if (onStack.contains(target)) {
          lowLinks[node] = _min(lowLinks[node]!, indices[target]!);
        }
        continue;
      }

      frame.removeLast();
      if (frame.isNotEmpty) {
        final parent = frame.last.$1;
        lowLinks[parent] = _min(lowLinks[parent]!, lowLinks[node]!);
      }
      if (lowLinks[node] == indices[node]) {
        final component = <String>[];
        while (true) {
          final popped = stack.removeLast();
          onStack.remove(popped);
          component.add(popped);
          if (popped == node) {
            break;
          }
        }
        components.add(component..sort());
      }
    }
  }

  return components;
}

int _min(int a, int b) => a < b ? a : b;
