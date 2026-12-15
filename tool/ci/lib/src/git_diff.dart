import 'dart:io';

/// Returns the line numbers this change adds, keyed by repository-relative
/// path. Only `lib/**/*.dart` is tracked because the coverage gate only counts
/// production code.
///
/// A two-dot `git diff <base> HEAD` is deliberate: on `pull_request` the
/// checkout is the merge of the base into the PR head, so the diff against the
/// base tip is exactly the PR's change, and it works with the shallow
/// single-commit fetch the workflow performs
/// (docs/design/ci_coverage_and_static_analysis_design.md §4.3).
Map<String, Set<int>> addedLines({
  required String repoRoot,
  required String baseRef,
}) {
  final result = Process.runSync('git', <String>[
    'diff',
    '-U0',
    '--no-color',
    '--no-ext-diff',
    baseRef,
    'HEAD',
    '--',
    'lib',
  ], workingDirectory: repoRoot);

  if (result.exitCode != 0) {
    throw ProcessException(
      'git',
      <String>['diff', baseRef, 'HEAD'],
      '${result.stderr}',
      result.exitCode,
    );
  }

  return _parseUnifiedDiff('${result.stdout}');
}

Map<String, Set<int>> _parseUnifiedDiff(String diff) {
  final added = <String, Set<int>>{};
  final hunkHeader = RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@');
  String? currentPath;

  for (final line in diff.split('\n')) {
    if (line.startsWith('+++ ')) {
      currentPath = _pathFromHeader(line.substring(4));
      continue;
    }

    if (line.startsWith('--- ')) {
      continue;
    }

    final match = hunkHeader.firstMatch(line);
    if (match != null && currentPath != null) {
      final start = int.parse(match.group(1)!);
      final count = match.group(2) == null ? 1 : int.parse(match.group(2)!);
      if (count > 0) {
        added
            .putIfAbsent(currentPath, () => <int>{})
            .addAll(Iterable<int>.generate(count, (index) => start + index));
      }
    }
  }

  return added;
}

/// `b/lib/foo.dart` -> `lib/foo.dart`; `/dev/null` (deleted file) -> null.
String? _pathFromHeader(String header) {
  var value = header.trim();
  if (value == '/dev/null') {
    return null;
  }
  if (value.startsWith('b/')) {
    value = value.substring(2);
  }
  return value.endsWith('.dart') ? value : null;
}

/// The production files this change adds outright, used by the
/// `new_files.min_percent` gate. Deleted and modified files are excluded.
Set<String> addedFiles({required String repoRoot, required String baseRef}) {
  final result = Process.runSync('git', <String>[
    'diff',
    '--diff-filter=A',
    '--name-only',
    baseRef,
    'HEAD',
    '--',
    'lib',
  ], workingDirectory: repoRoot);

  if (result.exitCode != 0) {
    throw ProcessException(
      'git',
      <String>['diff', '--diff-filter=A', baseRef, 'HEAD'],
      '${result.stderr}',
      result.exitCode,
    );
  }

  return {
    for (final line in (result.stdout as String).split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  };
}
