import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/preflight/change_set.dart';
import 'package:ssb_ci/src/preflight/coverage_selection.dart';
import 'package:ssb_ci/src/preflight/errors.dart';
import 'package:ssb_ci/src/preflight/preflight_plan.dart';
import 'package:ssb_ci/src/preflight/toolchain.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

const String _thresholdsYaml = '''
mode: enforce
exclude:
  - pattern: "lib/**/*.g.dart"
    category: generated
    reason: "build_runner generated code"
  - pattern: "lib/**/*_web.dart"
    category: platform_unreachable
    reason: "Web-only implementations"
diff:
  min_percent: 95.0
  min_changed_lines: 5
new_files:
  min_percent: 100.0
branch:
  min_percent: 90.0
directories:
  - path: "lib/ui/"
    min_percent: 95.0
total:
  min_percent: 97.0
''';

CoverageThresholds _thresholds() =>
    CoverageThresholds.parse(loadYaml(_thresholdsYaml) as YamlMap);

void _write(String root, Map<String, String> files) {
  files.forEach((path, content) {
    final file = File(p.join(root, path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  });
}

void _touch(String root, String path, {String content = ''}) {
  final file = File(p.join(root, path));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

void _git(String root, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: root);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
  }
}

String _commit(String root, String message) {
  _git(root, <String>['add', '.']);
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
  return '${result.stdout}'.trim();
}

const Toolchain _fakeToolchain = Toolchain(
  dart: ToolCommand(executable: 'dart'),
  flutter: ToolCommand(executable: 'flutter'),
);

List<String> _labels(FastPlan plan) => [
  for (final step in plan.steps) step.label,
];

void main() {
  group('toolchain resolution', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('ssb_preflight_toolchain_');
    });

    tearDown(() => temp.deleteSync(recursive: true));

    String pathWith(String directory) => directory;

    test('prefers fvm when .fvmrc exists and fvm is on PATH', () {
      _write(temp.path, <String, String>{'.fvmrc': '{"flutter": "3.50.2"}\n'});
      final bin = p.join(temp.path, 'bin');
      _touch(temp.path, 'bin/fvm');
      final toolchain = Toolchain.resolve(
        repoRoot: temp.path,
        environment: <String, String>{'PATH': pathWith(bin)},
      );
      expect(toolchain.dart.executable, p.join(bin, 'fvm'));
      expect(toolchain.dart.leadingArgs, <String>['dart']);
      expect(toolchain.flutter.leadingArgs, <String>['flutter']);
    });

    test('falls back to the checkout-local FVM SDK', () {
      _write(temp.path, <String, String>{
        '.fvmrc': '{"flutter": "3.50.2"}\n',
        '.fvm/flutter_sdk/bin/dart': '',
        '.fvm/flutter_sdk/bin/flutter': '',
      });
      final toolchain = Toolchain.resolve(
        repoRoot: temp.path,
        environment: const <String, String>{'PATH': ''},
      );
      expect(
        toolchain.dart.executable,
        p.join(temp.path, '.fvm', 'flutter_sdk', 'bin', 'dart'),
      );
      expect(
        toolchain.flutter.executable,
        p.join(temp.path, '.fvm', 'flutter_sdk', 'bin', 'flutter'),
      );
    });

    test('falls back to the home FVM versions directory', () {
      final home = p.join(temp.path, 'home');
      _write(temp.path, <String, String>{'.fvmrc': '{"flutter": "3.50.2"}\n'});
      _touch(temp.path, 'home/fvm/versions/3.50.2/bin/dart');
      _touch(temp.path, 'home/fvm/versions/3.50.2/bin/flutter');
      final toolchain = Toolchain.resolve(
        repoRoot: temp.path,
        environment: <String, String>{'PATH': '', 'HOME': home},
      );
      expect(
        toolchain.dart.executable,
        p.join(home, 'fvm', 'versions', '3.50.2', 'bin', 'dart'),
      );
    });

    test('falls back to PATH', () {
      final bin = p.join(temp.path, 'bin');
      _touch(temp.path, 'bin/dart');
      _touch(temp.path, 'bin/flutter');
      final toolchain = Toolchain.resolve(
        repoRoot: temp.path,
        environment: <String, String>{'PATH': bin},
      );
      expect(toolchain.dart.executable, p.join(bin, 'dart'));
      expect(toolchain.flutter.executable, p.join(bin, 'flutter'));
    });

    test('throws a clear error when no SDK is available', () {
      expect(
        () => Toolchain.resolve(
          repoRoot: temp.path,
          environment: const <String, String>{'PATH': ''},
        ),
        throwsA(isA<PreflightException>()),
      );
    });
  });

  group('change classification', () {
    test('recognises documentation-only paths', () {
      expect(isDocOnlyPath('docs/design/a.md'), isTrue);
      expect(isDocOnlyPath('README.md'), isTrue);
      expect(isDocOnlyPath('img/logo.png'), isTrue);
      expect(isDocOnlyPath('LICENSE'), isTrue);
      expect(isDocOnlyPath('lib/main.dart'), isFalse);
    });

    test('classifies change scopes', () {
      const changes = ChangeSet(<String>{
        'lib/state/a.dart',
        'test/state/a_test.dart',
        'tool/ci/bin/x.dart',
        '.github/workflows/ci.yml',
        'deploy/cloudflare/src/index.ts',
        'tool/ci/helper.py',
      });
      expect(changes.isDocOnly, isFalse);
      expect(changes.touchesApp, isTrue);
      expect(changes.touchesCheckedRoots, isTrue);
      expect(changes.touchesCoverageInputs, isTrue);
      expect(changes.touchesLib, isTrue);
      expect(changes.touchesGithub, isTrue);
      expect(changes.touchesCloudflare, isTrue);
      expect(changes.touchesPython, isTrue);
    });
  });

  group('fast plan', () {
    late Directory repo;

    setUp(() {
      repo = Directory.systemTemp.createTempSync('ssb_preflight_plan_');
      _write(repo.path, <String, String>{
        'tool/alpha/pubspec.yaml': 'name: alpha\n',
        'tool/alpha/.dart_tool/package_config.json': '{}\n',
        'tool/beta/pubspec.yaml': 'name: beta\n',
        'tool/beta/.dart_tool/package_config.json': '{}\n',
      });
    });

    tearDown(() => repo.deleteSync(recursive: true));

    FastPlan planFor(
      ChangeSet changes, {
      bool staged = true,
      String? baseRef,
      String pathDirectory = '',
    }) {
      return buildFastPlan(
        repoRoot: repo.path,
        changes: changes,
        staged: staged,
        baseRef: baseRef,
        toolchain: _fakeToolchain,
        locator: CommandLocator(
          environment: <String, String>{'PATH': pathDirectory},
        ),
        reportDir: p.join(repo.path, 'tmp-report'),
      );
    }

    test('staged app change formats only staged Dart files', () {
      _touch(repo.path, 'lib/a.dart');
      final plan = planFor(const ChangeSet(<String>{'lib/a.dart'}));
      expect(_labels(plan), <String>[
        'dart format (staged files)',
        'flutter analyze',
        'static_checks',
      ]);
      expect(plan.steps.first.arguments, containsAll(<String>['lib/a.dart']));
      expect(plan.steps.last.arguments, contains('--repo'));
    });

    test('staged tool change analyzes only the affected package', () {
      _touch(repo.path, 'tool/alpha/bin/x.dart');
      final plan = planFor(const ChangeSet(<String>{'tool/alpha/bin/x.dart'}));
      expect(_labels(plan), <String>[
        'dart format (staged files)',
        'dart analyze (tool/alpha)',
        'static_checks',
      ]);
    });

    test('full mode checks every package and runs the full formatter', () {
      final plan = planFor(const ChangeSet(<String>{}), staged: false);
      expect(_labels(plan), <String>[
        'dart format',
        'flutter analyze',
        'dart analyze (tool/alpha)',
        'dart analyze (tool/beta)',
        'static_checks',
      ]);
      expect(
        plan.steps.first.arguments,
        containsAllInOrder(<String>['lib', 'test', 'tool']),
      );
    });

    test('missing package config adds a pub get before analysis', () {
      File(
        p.join(repo.path, 'tool', 'alpha', '.dart_tool', 'package_config.json'),
      ).deleteSync();
      _touch(repo.path, 'tool/alpha/bin/x.dart');
      final plan = planFor(const ChangeSet(<String>{'tool/alpha/bin/x.dart'}));
      expect(
        _labels(plan),
        containsAllInOrder(<String>[
          'dart pub get (tool/alpha)',
          'dart analyze (tool/alpha)',
        ]),
      );
    });

    test('passes base-ref to static checks in PR mode', () {
      final plan = planFor(
        const ChangeSet(<String>{'lib/a.dart'}),
        staged: false,
        baseRef: 'deadbeef',
      );
      final staticChecks = plan.steps.firstWhere(
        (step) => step.label == 'static_checks',
      );
      expect(staticChecks.arguments, contains('--base-ref'));
      expect(staticChecks.arguments, contains('deadbeef'));
    });

    test('runs actionlint only when installed and workflows changed', () {
      final bin = p.join(repo.path, 'tools');
      _touch(repo.path, 'tools/actionlint');
      final withTool = planFor(
        const ChangeSet(<String>{'.github/workflows/ci.yml'}),
        pathDirectory: bin,
      );
      expect(_labels(withTool), contains('actionlint'));

      final withoutTool = planFor(
        const ChangeSet(<String>{'.github/workflows/ci.yml'}),
      );
      expect(_labels(withoutTool), isNot(contains('actionlint')));
      expect(
        withoutTool.notes.join(' '),
        contains('actionlint is not installed'),
      );
    });

    test('runs Cloudflare checks only with npm and node_modules', () {
      final bin = p.join(repo.path, 'tools');
      _touch(repo.path, 'tools/npm');
      const changes = ChangeSet(<String>{'deploy/cloudflare/src/index.ts'});

      final missingModules = planFor(changes, pathDirectory: bin);
      expect(_labels(missingModules), isNot(contains('Cloudflare lint')));
      expect(
        missingModules.notes.join(' '),
        contains('node_modules is missing'),
      );

      Directory(p.join(repo.path, 'deploy', 'cloudflare', 'node_modules'))
          .createSync(recursive: true);
      final withModules = planFor(changes, pathDirectory: bin);
      expect(
        _labels(withModules),
        containsAllInOrder(<String>[
          'Cloudflare share-i18n check',
          'Cloudflare typecheck',
          'Cloudflare lint',
        ]),
      );
    });

    test('runs ruff only when installed and Python files changed', () {
      final bin = p.join(repo.path, 'tools');
      _touch(repo.path, 'tools/ruff');
      const changes = ChangeSet(<String>{'tool/ci/helper.py'});
      final withTool = planFor(changes, pathDirectory: bin);
      expect(
        _labels(withTool),
        containsAllInOrder(<String>['ruff check', 'ruff format --check']),
      );

      final withoutTool = planFor(changes);
      expect(_labels(withoutTool), isNot(contains('ruff check')));
      expect(withoutTool.notes.join(' '), contains('ruff is not installed'));
    });

    test('staged non-Dart change skips formatting with a note', () {
      final plan = planFor(
        const ChangeSet(<String>{'.github/workflows/ci.yml'}),
      );
      expect(_labels(plan), isNot(contains('dart format (staged files)')));
      expect(plan.notes.join(' '), contains('skipping format'));
    });
  });

  group('coverage selection', () {
    test('local config keeps diff and new-file gates only', () {
      final thresholds = _thresholds();
      final local = CoverageThresholds.parse(
        loadYaml(buildLocalCoverageConfig(thresholds)) as YamlMap,
      );
      expect(local.enforce, isTrue);
      expect(local.diff.minPercent, 95);
      expect(local.diff.minChangedLines, 5);
      expect(local.newFiles.minPercent, 100);
      expect(local.branch.minPercent, 0);
      expect(local.directories, isEmpty);
      expect(local.total.minPercent, 0);
      expect(local.exclusions.length, 2);
    });

    test('skips when no lib or test files changed', () {
      final selection = selectCoverage(
        changes: const ChangeSet(<String>{'tool/ci/bin/preflight.dart'}),
        allTests: false,
        addedLibFiles: const <String>{},
        excludeGlobs: _thresholds().excludeGlobs,
        fileExists: (_) => true,
      );
      expect(selection.kind, CoverageSelectionKind.skip);
    });

    test('selects changed tests and ignores deleted ones', () {
      final selection = selectCoverage(
        changes: const ChangeSet(<String>{
          'lib/a.dart',
          'test/a_test.dart',
          'test/deleted_test.dart',
        }),
        allTests: false,
        addedLibFiles: const <String>{},
        excludeGlobs: _thresholds().excludeGlobs,
        fileExists: (path) => path != 'test/deleted_test.dart',
      );
      expect(selection.kind, CoverageSelectionKind.selectedTests);
      expect(selection.testFiles, <String>['test/a_test.dart']);
    });

    test('runs all tests when requested', () {
      final selection = selectCoverage(
        changes: const ChangeSet(<String>{'lib/a.dart'}),
        allTests: true,
        addedLibFiles: const <String>{},
        excludeGlobs: _thresholds().excludeGlobs,
        fileExists: (_) => true,
      );
      expect(selection.kind, CoverageSelectionKind.allTests);
    });

    test('errors when lib changed without tests and lists new files', () {
      final selection = selectCoverage(
        changes: const ChangeSet(<String>{'lib/a.dart'}),
        allTests: false,
        addedLibFiles: const <String>{
          'lib/new_feature.dart',
          'lib/new_feature_web.dart',
          'lib/new_feature.g.dart',
        },
        excludeGlobs: _thresholds().excludeGlobs,
        fileExists: (_) => true,
      );
      expect(selection.kind, CoverageSelectionKind.error);
      expect(selection.addedLibFiles, <String>['lib/new_feature.dart']);
      expect(selection.message, contains('lib/new_feature.dart'));
      expect(selection.message, contains('--all-tests'));
    });

    test('skips when only non-test files under test/ changed', () {
      final selection = selectCoverage(
        changes: const ChangeSet(<String>{'test/support/helper.dart'}),
        allTests: false,
        addedLibFiles: const <String>{},
        excludeGlobs: _thresholds().excludeGlobs,
        fileExists: (_) => true,
      );
      expect(selection.kind, CoverageSelectionKind.skip);
    });
  });

  group('git integration', () {
    late Directory repo;

    setUp(() {
      repo = Directory.systemTemp.createTempSync('ssb_preflight_git_');
      _git(repo.path, <String>['init']);
      _write(repo.path, <String, String>{
        'lib/base.dart': 'void base() {}\n',
        'pubspec.yaml': 'name: app\n',
      });
      _commit(repo.path, 'base');
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('infers the closest remote base branch', () {
      final client = GitClient(repoRoot: repo.path);
      final baseSha = client.resolveMergeBase('HEAD');
      _git(repo.path, <String>[
        'update-ref',
        'refs/remotes/origin/main',
        baseSha,
      ]);
      _git(repo.path, <String>['checkout', '-b', 'release']);
      _write(repo.path, <String, String>{
        'lib/release.dart': 'void release() {}\n',
      });
      final releaseSha = _commit(repo.path, 'release');
      _git(repo.path, <String>[
        'update-ref',
        'refs/remotes/origin/release/v0.5.0',
        releaseSha,
      ]);
      _git(repo.path, <String>['checkout', '-b', 'feature']);
      _write(repo.path, <String, String>{
        'lib/feature.dart': 'void feature() {}\n',
      });
      _commit(repo.path, 'feature');

      expect(client.inferBaseRef(), 'origin/release/v0.5.0');
      expect(client.resolveMergeBase('origin/release/v0.5.0'), releaseSha);
      expect(client.changesSince(releaseSha), contains('lib/feature.dart'));
    });

    test('reports deleted files as changes', () {
      File(p.join(repo.path, 'lib', 'base.dart')).deleteSync();
      final client = GitClient(repoRoot: repo.path);
      expect(client.workingTreeChanges(), contains('lib/base.dart'));
      _git(repo.path, <String>['add', 'lib/base.dart']);
      expect(client.stagedChanges(), contains('lib/base.dart'));
    });

    test('separates staged, working-tree and added files', () {
      final client = GitClient(repoRoot: repo.path);
      _write(repo.path, <String, String>{
        'lib/staged.dart': 'void staged() {}\n',
        'lib/unstaged.dart': 'void unstaged() {}\n',
        'lib/untracked.dart': 'void untracked() {}\n',
      });
      _git(repo.path, <String>['add', 'lib/staged.dart']);

      expect(client.stagedChanges(), <String>{'lib/staged.dart'});
      expect(
        client.workingTreeChanges(),
        containsAll(<String>[
          'lib/staged.dart',
          'lib/unstaged.dart',
          'lib/untracked.dart',
        ]),
      );
      expect(
        client.addedFilesSince('HEAD', scope: 'lib'),
        containsAll(<String>['lib/staged.dart', 'lib/untracked.dart']),
      );
    });
  });

  group('preflight CLI', () {
    late Directory repo;

    setUp(() {
      repo = Directory.systemTemp.createTempSync('ssb_preflight_cli_');
      _git(repo.path, <String>['init']);
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('passes documentation-only staged changes quickly', () {
      _write(repo.path, <String, String>{'docs/guide.md': '# Guide\n'});
      _git(repo.path, <String>['add', 'docs/guide.md']);
      final result = Process.runSync(Platform.resolvedExecutable, <String>[
        'run',
        'bin/preflight.dart',
        '--fast',
        '--staged',
        '--repo',
        repo.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect('${result.stdout}', contains('documentation-only'));
    });

    test('passes when nothing is staged', () {
      final result = Process.runSync(Platform.resolvedExecutable, <String>[
        'run',
        'bin/preflight.dart',
        '--fast',
        '--staged',
        '--repo',
        repo.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect('${result.stdout}', contains('nothing to check'));
    });

    test('rejects conflicting modes', () {
      final result = Process.runSync(Platform.resolvedExecutable, <String>[
        'run',
        'bin/preflight.dart',
        '--fast',
        '--pr',
        '--repo',
        repo.path,
      ]);
      expect(result.exitCode, 64);
      expect('${result.stderr}', contains('exactly one of --fast or --pr'));
    });

    test('cli usage mentions both modes', () {
      final result = Process.runSync(Platform.resolvedExecutable, <String>[
        'run',
        'bin/preflight.dart',
      ]);
      expect(result.exitCode, 64);
      expect('${result.stdout}${result.stderr}', contains('Usage:'));
    });
  });
}
