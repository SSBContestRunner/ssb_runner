import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/changed_tests.dart';
import 'package:test/test.dart';

void _git(String root, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: root);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
  }
}

void _write(String root, String path, String content) {
  final file = File(p.join(root, path));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

String _commit(String root, String message) {
  _git(root, <String>['add', '-A']);
  _git(root, <String>[
    '-c',
    'user.name=ci',
    '-c',
    'user.email=ci@example.com',
    'commit',
    '-m',
    message,
  ]);
  final result = Process.runSync('git', <String>[
    'rev-parse',
    'HEAD',
  ], workingDirectory: root);
  return (result.stdout as String).trim();
}

void main() {
  group('git changed-test selection', () {
    late Directory repo;
    late String base;

    setUp(() async {
      repo = await Directory.systemTemp.createTemp('changed_tests_git_');
      _git(repo.path, <String>['init']);
      _write(repo.path, 'lib/a.dart', 'int a() => 1;\n');
      _write(repo.path, 'test/root_test.dart', 'void main() {}\n');
      _write(repo.path, 'test/ui/nested_test.dart', 'void main() {}\n');
      _write(repo.path, 'test/renamed_source_test.dart', 'void main() {}\n');
      _write(repo.path, 'test/deleted_test.dart', 'void main() {}\n');
      base = _commit(repo.path, 'base');
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('uses :(glob) to include root, modified, added and renamed tests', () {
      _write(repo.path, 'lib/a.dart', 'int a() => 2;\n');
      _write(repo.path, 'test/root_test.dart', 'void main() {print(1);}\n');
      _write(
        repo.path,
        'test/ui/nested_test.dart',
        'void main() {print(1);}\n',
      );
      _write(repo.path, 'test/added_test.dart', 'void main() {}\n');
      _git(repo.path, <String>[
        'mv',
        'test/renamed_source_test.dart',
        'test/renamed_target_test.dart',
      ]);
      _write(repo.path, 'test/deleted_test.dart', 'void main() {print(2);}\n');
      File(p.join(repo.path, 'test/deleted_test.dart')).deleteSync();
      final head = _commit(repo.path, 'pr');

      final selection = selectChangedTests(repoRoot: repo.path, baseRef: base);
      expect(selection.baseRef, base);
      expect(selection.files, <String>[
        'test/added_test.dart',
        'test/renamed_target_test.dart',
        'test/root_test.dart',
        'test/ui/nested_test.dart',
      ]);
      expect(selection.files, isNot(contains('test/deleted_test.dart')));
      // The same query through the real git process must match the head.
      final raw = Process.runSync('git', <String>[
        'diff',
        '--name-only',
        '--diff-filter=AMR',
        base,
        head,
        '--',
        changedTestPathspec,
      ], workingDirectory: repo.path);
      expect(
        (raw.stdout as String)
            .split('\n')
            .where((line) => line.isNotEmpty)
            .toSet(),
        selection.files.toSet(),
      );
    });

    test('returns a valid empty list when no test changed', () {
      _write(repo.path, 'lib/a.dart', 'int a() => 3;\n');
      _commit(repo.path, 'lib only');
      final selection = selectChangedTests(repoRoot: repo.path, baseRef: base);
      expect(selection.files, isEmpty);
      expect(selection.isEmpty, isTrue);
    });

    test('fails loudly when the base commit is missing', () {
      expect(
        () => selectChangedTests(
          repoRoot: repo.path,
          baseRef: '0123456789abcdef0123456789abcdef01234567',
        ),
        throwsA(isA<ChangedTestsException>()),
      );
    });
  });

  group('changed-test reruns', () {
    late Directory repo;
    late String base;
    late String output;

    setUp(() async {
      repo = await Directory.systemTemp.createTemp('changed_tests_run_');
      _git(repo.path, <String>['init']);
      _write(repo.path, 'lib/a.dart', 'int a() => 1;\n');
      base = _commit(repo.path, 'base');
      _write(repo.path, 'test/changed_test.dart', 'void main() {}\n');
      _commit(repo.path, 'pr');
      output = p.join(repo.path, 'coverage', 'changed-tests.json');
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('runs five randomized rounds without coverage flags', () async {
      final calls = <List<String>>[];
      final runner = ChangedTestsRunner(
        repoRoot: repo.path,
        baseRef: base,
        outputPath: output,
        parallelism: 2,
        processRunner: (arguments) async {
          calls.add(arguments);
          return const CommandOutcome(
            exitCode: 0,
            output: 'Shuffling test order with seed=123\n',
            seed: '123',
            durationMs: 5,
          );
        },
      );
      final result = await runner.run();
      expect(result.passed, isTrue);
      expect(result.status, 'passed');
      expect(result.roundsCompleted, defaultChangedTestRounds);
      expect(calls, hasLength(defaultChangedTestRounds));
      expect(result.files, <String>['test/changed_test.dart']);
      for (final args in calls) {
        expect(args, containsAll(<String>['test', '--no-pub']));
        expect(args, contains('--test-randomize-ordering-seed'));
        expect(args, isNot(contains('--coverage')));
        expect(args, isNot(contains('--branch-coverage')));
        expect(args, isNot(contains('coverage')));
      }
      final saved =
          jsonDecode(File(output).readAsStringSync()) as Map<String, Object?>;
      expect(saved['file_count'], 1);
      expect(saved['shard_count'], 1);
      expect(saved['rounds'], hasLength(5));
      expect(saved['rounds_completed'], 5);
    });

    test('shards large changed sets and bounds shard concurrency', () async {
      for (var index = 0; index < 34; index++) {
        _write(
          repo.path,
          'test/many_${index.toString().padLeft(2, '0')}_test.dart',
          'void main() {}\n',
        );
      }
      final baseSha = base;
      _commit(repo.path, 'many tests');
      final calls = <List<String>>[];
      final runner = ChangedTestsRunner(
        repoRoot: repo.path,
        baseRef: baseSha,
        outputPath: output,
        parallelism: 4,
        processRunner: (arguments) async {
          calls.add(arguments);
          return const CommandOutcome(
            exitCode: 0,
            output: '',
            seed: '456',
            durationMs: 1,
          );
        },
      );
      final result = await runner.run();
      expect(result.passed, isTrue);
      expect(result.files.length, 35);
      expect(result.shards, 2);
      expect(result.parallelism, 2);
      expect(calls, hasLength(10));
    });

    test('preserves failed round and seed and fails explicitly', () async {
      final runner = ChangedTestsRunner(
        repoRoot: repo.path,
        baseRef: base,
        outputPath: output,
        processRunner: (arguments) async {
          return const CommandOutcome(
            exitCode: 1,
            output: 'flake',
            seed: '999',
            durationMs: 2,
          );
        },
      );
      final result = await runner.run();
      expect(result.passed, isFalse);
      expect(result.status, 'failed');
      expect(result.roundsCompleted, 1);
      expect(result.rounds.single.seeds, <String>['999']);
      expect(result.error, contains('Failed round(s) 1'));
      expect(result.error, contains('999'));
      final summary = renderChangedTestsSummary(result);
      expect(summary, contains('999'));
      expect(summary, contains('fail'));
    });

    test('reports selection failure without rerunning', () async {
      final runner = ChangedTestsRunner(
        repoRoot: repo.path,
        baseRef: 'deadbeef',
        outputPath: output,
        processRunner: (arguments) async {
          fail('must not run tests when selection fails');
        },
      );
      final result = await runner.run();
      expect(result.passed, isFalse);
      expect(result.status, 'selection_failed');
      expect(result.rounds, isEmpty);
      expect(result.error, contains('not available'));
      expect(File(output).existsSync(), isTrue);
    });

    test('empty diff reports no_changed_tests as a pass', () async {
      final emptyRepo = await Directory.systemTemp.createTemp('changed_empty_');
      addTearDown(() => emptyRepo.deleteSync(recursive: true));
      _git(emptyRepo.path, <String>['init']);
      _write(emptyRepo.path, 'lib/a.dart', 'int a() => 1;\n');
      final baseSha = _commit(emptyRepo.path, 'base');
      _write(emptyRepo.path, 'lib/a.dart', 'int a() => 2;\n');
      _commit(emptyRepo.path, 'lib change');
      final emptyOutput = p.join(emptyRepo.path, 'result.json');
      final runner = ChangedTestsRunner(
        repoRoot: emptyRepo.path,
        baseRef: baseSha,
        outputPath: emptyOutput,
        processRunner: (arguments) async => fail('must not run tests'),
      );
      final result = await runner.run();
      expect(result.passed, isTrue);
      expect(result.status, 'no_changed_tests');
      expect(result.files, isEmpty);
      expect(File(emptyOutput).existsSync(), isTrue);
    });
  });
}
