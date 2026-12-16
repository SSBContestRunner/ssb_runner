import 'dart:io';

import 'package:ssb_ci/src/preflight/errors.dart';

/// Git queries used by the preflight commands.
class GitClient {
  new({required this.repoRoot});

  final String repoRoot;

  ProcessResult _run(List<String> args) =>
      Process.runSync('git', args, workingDirectory: repoRoot);

  String _runChecked(List<String> args) {
    final result = _run(args);
    if (result.exitCode != 0) {
      final stderrText = '${result.stderr}'.trim();
      throw PreflightException(
        'git ${args.join(' ')} failed'
        '${stderrText.isEmpty ? '' : ': $stderrText'}',
      );
    }
    return '${result.stdout}';
  }

  Set<String> stagedChanges() {
    return _splitLines(
      _runChecked(<String>[
        'diff',
        '--cached',
        '--name-only',
        '--diff-filter=ACMRD',
      ]),
    );
  }

  Set<String> workingTreeChanges() {
    final changed = _splitLines(
      _runChecked(<String>[
        'diff',
        '--name-only',
        '--diff-filter=ACMRD',
        'HEAD',
      ]),
    );
    return <String>{...changed, ..._untracked()};
  }

  Set<String> changesSince(String baseRef) {
    final changed = _splitLines(
      _runChecked(<String>[
        'diff',
        '--name-only',
        '--diff-filter=ACMRD',
        baseRef,
      ]),
    );
    return <String>{...changed, ..._untracked()};
  }

  Set<String> addedFilesSince(String baseRef, {String? scope}) {
    final args = <String>['diff', '--diff-filter=A', '--name-only', baseRef];
    if (scope != null) {
      args.addAll(<String>['--', scope]);
    }
    final added = _splitLines(_runChecked(args));
    final untrackedArgs = <String>[
      'ls-files',
      '--others',
      '--exclude-standard',
      if (scope != null) ...<String>['--', scope],
    ];
    return <String>{...added, ..._splitLines(_runChecked(untrackedArgs))};
  }

  String resolveMergeBase(String baseRef) {
    final result = _run(<String>['merge-base', baseRef, 'HEAD']);
    if (result.exitCode != 0) {
      throw PreflightException(
        'Could not resolve the merge base between `$baseRef` and HEAD. '
        'Fetch the base branch first.',
      );
    }
    final value = '${result.stdout}'.trim();
    if (value.isEmpty) {
      throw PreflightException(
        'Git returned an empty merge base for `$baseRef` and HEAD.',
      );
    }
    return value;
  }

  /// Picks the remote base branch (`origin/main`, `origin/dev` or
  /// `origin/release/*`) whose merge base is closest to HEAD.
  String inferBaseRef() {
    final refsResult = _run(<String>[
      'for-each-ref',
      '--format=%(refname:short)',
      'refs/remotes/origin',
    ]);
    if (refsResult.exitCode != 0) {
      throw const PreflightException(
        'Could not list remote branches under refs/remotes/origin. Pass '
        '--base-ref explicitly.',
      );
    }
    final available = _splitLines('${refsResult.stdout}');
    final releaseRefs =
        available.where((ref) => ref.startsWith('origin/release/')).toList()
          ..sort();
    final candidates = <String>[
      if (available.contains('origin/main')) 'origin/main',
      ...releaseRefs,
      if (available.contains('origin/dev')) 'origin/dev',
    ];
    String? best;
    var bestDistance = 1 << 30;
    for (final candidate in candidates) {
      final baseResult = _run(<String>['merge-base', candidate, 'HEAD']);
      if (baseResult.exitCode != 0) {
        continue;
      }
      final baseSha = '${baseResult.stdout}'.trim();
      if (baseSha.isEmpty) {
        continue;
      }
      final countResult = _run(<String>[
        'rev-list',
        '--count',
        '$baseSha..HEAD',
      ]);
      if (countResult.exitCode != 0) {
        continue;
      }
      final distance = int.tryParse('${countResult.stdout}'.trim()) ?? 1 << 30;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = candidate;
      }
    }
    if (best == null) {
      throw const PreflightException(
        'Could not infer a base branch (origin/main, origin/dev or '
        'origin/release/*). Pass --base-ref explicitly.',
      );
    }
    return best;
  }

  Set<String> _untracked() {
    return _splitLines(
      _runChecked(<String>['ls-files', '--others', '--exclude-standard']),
    );
  }

  Set<String> _splitLines(String output) {
    return <String>{
      for (final raw in output.split('\n'))
        if (raw.trim().isNotEmpty) raw.trim(),
    };
  }
}

/// Classified repository-relative paths changed by the current preflight.
class ChangeSet {
  const new(this.paths);

  final Set<String> paths;

  bool get isEmpty => paths.isEmpty;

  bool get isDocOnly => paths.isNotEmpty && paths.every(isDocOnlyPath);

  bool get touchesApp => paths.any(_isAppPath);

  bool get touchesCheckedRoots => paths.any(
    (path) =>
        path.startsWith('lib/') ||
        path.startsWith('test/') ||
        path.startsWith('tool/'),
  );

  bool get touchesCoverageInputs =>
      paths.any((path) => path.startsWith('lib/') || path.startsWith('test/'));

  bool get touchesLib => paths.any((path) => path.startsWith('lib/'));

  bool get touchesGithub => paths.any((path) => path.startsWith('.github/'));

  bool get touchesCloudflare =>
      paths.any((path) => path.startsWith('deploy/cloudflare/'));

  bool get touchesPython =>
      paths.any((path) => path.startsWith('tool/') && path.endsWith('.py'));
}

/// Documentation-only changes never need to wake up the toolchains.
bool isDocOnlyPath(String path) {
  final normalized = path.replaceAll(r'\', '/');
  return normalized.startsWith('docs/') ||
      normalized.endsWith('.md') ||
      normalized.startsWith('img/') ||
      normalized == 'LICENSE';
}

bool _isAppPath(String path) {
  return path.startsWith('lib/') ||
      path.startsWith('test/') ||
      path == 'pubspec.yaml' ||
      path == 'pubspec.lock' ||
      path == 'analysis_options.yaml' ||
      path == 'l10n.yaml' ||
      path == '.fvmrc';
}
