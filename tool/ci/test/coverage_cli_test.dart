import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _git(String root, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: root);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
  }
}

ProcessResult _runDart(List<String> args, {String? workingDirectory}) {
  return Process.runSync(
    Platform.resolvedExecutable,
    args,
    workingDirectory: workingDirectory ?? Directory.current.path,
  );
}

void main() {
  late Directory repo;
  late String baseSha;

  setUp(() async {
    repo = await Directory.systemTemp.createTemp('coverage_cli_');
    _git(repo.path, <String>['init']);
    File(p.join(repo.path, 'lib', 'a.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('void a() {}\n');
    File(p.join(repo.path, 'pubspec.yaml')).writeAsStringSync('name: app\n');
    _git(repo.path, <String>['add', '-A']);
    _git(repo.path, <String>[
      '-c',
      'user.name=ci',
      '-c',
      'user.email=ci@example.com',
      'commit',
      '-m',
      'base',
    ]);
    baseSha =
        (Process.runSync('git', <String>[
                  'rev-parse',
                  'HEAD',
                ], workingDirectory: repo.path).stdout
                as String)
            .trim();
    File(p.join(repo.path, 'coverage', 'lcov.info'))
      ..createSync(recursive: true)
      ..writeAsStringSync('''
TN:
SF:lib/a.dart
DA:1,1
DA:2,1
BRDA:1,0,0,1
BRDA:1,0,1,1
LF:2
LH:2
BRF:2
BRH:2
end_of_record
''');
  });

  tearDown(() => repo.deleteSync(recursive: true));

  String writeConfig({double branch = 90}) {
    final path = p.join(repo.path, 'coverage_thresholds.yaml');
    File(path).writeAsStringSync('''
mode: enforce
exclude: []
diff:
  min_percent: 95.0
  min_changed_lines: 5
new_files:
  min_percent: 100.0
branch:
  min_percent: $branch
total:
  min_percent: 0
''');
    return path;
  }

  String gitHead() =>
      (Process.runSync('git', <String>[
                'rev-parse',
                'HEAD',
              ], workingDirectory: repo.path).stdout
              as String)
          .trim();

  test('report exits 0 and writes a valid manifest with commit', () {
    final config = writeConfig();
    final result = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'report',
      '--repo',
      repo.path,
      '--config',
      config,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final manifest = jsonDecode(
      File(p.join(repo.path, 'coverage', 'report', 'manifest.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(manifest['status'], 'passed');
    expect(manifest['report_valid'], isTrue);
    expect(manifest['commit'], gitHead());
    expect(manifest['filtered_lcov_sha256'], hasLength(64));
    expect(
      File(p.join(repo.path, 'coverage', 'report', 'summary.md'))
          .readAsStringSync(),
      contains(gitHead()),
    );
  });

  test('report threshold miss exits 1 but keeps a complete report', () {
    File(p.join(repo.path, 'coverage', 'lcov.info')).writeAsStringSync('''
TN:
SF:lib/a.dart
DA:1,1
DA:2,1
BRDA:1,0,0,1
BRDA:1,0,1,0
LF:2
LH:2
BRF:2
BRH:1
end_of_record
''');
    final config = writeConfig(branch: 90);
    final result = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'report',
      '--repo',
      repo.path,
      '--config',
      config,
    ]);
    expect(result.exitCode, 1);
    expect(
      File(p.join(repo.path, 'coverage', 'lcov.filtered.info')).existsSync(),
      isTrue,
    );
    final manifest = jsonDecode(
      File(p.join(repo.path, 'coverage', 'report', 'manifest.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(manifest['status'], 'threshold_failed');
    expect(manifest['report_valid'], isTrue);
    expect(manifest['misses'], isNotEmpty);
  });

  test('missing raw LCOV exits 2 and removes stale outputs', () {
    final config = writeConfig();
    final filtered = File(p.join(repo.path, 'coverage', 'lcov.filtered.info'))
      ..writeAsStringSync('stale');
    File(p.join(repo.path, 'coverage', 'lcov.info')).deleteSync();
    final result = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'report',
      '--repo',
      repo.path,
      '--config',
      config,
      '--run-url',
      'https://example.test/run/1',
    ]);
    expect(result.exitCode, 2);
    expect(filtered.existsSync(), isFalse);
    final manifest = jsonDecode(
      File(p.join(repo.path, 'coverage', 'report', 'manifest.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(manifest['status'], 'generation_failed');
    expect(manifest['report_valid'], isFalse);
    final comment = File(
      p.join(repo.path, 'coverage', 'report', 'pr-comment.md'),
    ).readAsStringSync();
    expect(comment, contains(gitHead()));
    expect(comment, contains('No LCOV file'));
  });

  test('missing base ref is a generation failure, not an empty diff', () {
    final config = writeConfig();
    final result = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'report',
      '--repo',
      repo.path,
      '--config',
      config,
      '--base-ref',
      '0123456789abcdef0123456789abcdef01234567',
    ]);
    expect(result.exitCode, 2);
    final manifest = jsonDecode(
      File(p.join(repo.path, 'coverage', 'report', 'manifest.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(manifest['status'], 'generation_failed');
    expect(manifest['report_valid'], isFalse);
  });

  test('duration judging accepts exactly 300s and rejects 300.001s', () {
    final resultFile = File(p.join(repo.path, 'result.json'));
    _writeDuration(resultFile, 300000);
    final atLimit = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'judge-duration',
      '--repo',
      repo.path,
      '--result',
      resultFile.path,
      '--budget-seconds',
      '300',
    ]);
    expect(atLimit.exitCode, 0);

    _writeDuration(resultFile, 300001);
    final overLimit = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'judge-duration',
      '--repo',
      repo.path,
      '--result',
      resultFile.path,
      '--budget-seconds',
      '300',
    ]);
    expect(overLimit.exitCode, 1);
  });

  test('base ref is available for diff report after base commit', () {
    final config = writeConfig();
    final result = _runDart(<String>[
      'run',
      'bin/coverage.dart',
      'report',
      '--repo',
      repo.path,
      '--config',
      config,
      '--base-ref',
      baseSha,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}

void _writeDuration(File file, int milliseconds) {
  file.writeAsStringSync(
    jsonEncode(<String, Object?>{'duration_ms': milliseconds}),
  );
}
