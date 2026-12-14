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

/// A throwaway git repository, for the checks that compare against a base ref.
class GitRepo {
  new _(this.root);

  /// Initialises an empty repository with a minimal `pubspec.yaml`.
  static Future<GitRepo> create() async {
    final dir = await Directory.systemTemp.createTemp('ssb_ci_git_');
    final repo = GitRepo._(dir.path);
    File(p.join(dir.path, 'pubspec.yaml'))
      ..createSync(recursive: true)
      ..writeAsStringSync('name: app\n');
    repo._git(['init']);
    return repo;
  }

  final String root;

  /// Writes [files] without touching the index.
  void write(Map<String, String> files) {
    files.forEach((path, content) {
      final file = File(p.join(root, path));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
    });
  }

  /// Writes [files] and commits them; returns the new revision.
  String commit(Map<String, String> files, {String message = 'fixture'}) {
    write(files);
    _git(['add', ...files.keys]);
    _git([
      '-c',
      'user.name=ci',
      '-c',
      'user.email=ci@example.com',
      'commit',
      '-m',
      message,
    ]);
    final rev = Process.runSync('git', [
      'rev-parse',
      'HEAD',
    ], workingDirectory: root);
    return (rev.stdout as String).trim();
  }

  void delete() => Directory(root).deleteSync(recursive: true);

  void _git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root);
    if (result.exitCode != 0) {
      throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
    }
  }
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
ComplexityPolicy strictPolicy({
  Map<String, FunctionLimit> baseline = const {},
}) => ComplexityPolicy(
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
  baseline: baseline,
);
