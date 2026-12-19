import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/timing.dart';
import 'package:test/test.dart';

ProcessResult _runDart(List<String> args, {Map<String, String>? environment}) {
  return Process.runSync(
    Platform.resolvedExecutable,
    <String>['run', 'bin/coverage.dart', ...args],
    workingDirectory: Directory.current.path,
    environment: environment,
  );
}

String _fakeFlutterScript({
  required String repoPath,
  required bool writeEvents,
  required int exitCode,
}) {
  final events = <String>[
    jsonEncode(<String, Object?>{'type': 'start', 'time': 0}),
    jsonEncode(<String, Object?>{
      'type': 'suite',
      'time': 5,
      'suite': <String, Object?>{
        'id': 0,
        'path': p.join(repoPath, 'test', 'a_test.dart'),
      },
    }),
    jsonEncode(<String, Object?>{
      'type': 'testStart',
      'time': 20,
      'test': <String, Object?>{'id': 1, 'suiteID': 0, 'name': 'loading'},
    }),
    jsonEncode(<String, Object?>{
      'type': 'testDone',
      'time': 40,
      'testID': 1,
      'result': 'success',
      'hidden': true,
      'skipped': false,
    }),
    jsonEncode(<String, Object?>{
      'type': 'testStart',
      'time': 50,
      'test': <String, Object?>{'id': 2, 'suiteID': 0, 'name': 'case'},
    }),
    jsonEncode(<String, Object?>{
      'type': 'print',
      'time': 60,
      'testID': 2,
      'message': 'SECRET_TOKEN=do-not-store',
    }),
    jsonEncode(<String, Object?>{
      'type': 'testDone',
      'time': 120,
      'testID': 2,
      'result': 'success',
      'hidden': false,
      'skipped': false,
    }),
    jsonEncode(<String, Object?>{'type': 'done', 'time': 130, 'success': true}),
  ].join('\n');
  final catBlock = writeEvents
      ? '''
if [ -n "\$events" ]; then
  cat > "\$events" <<'EVENTS_EOF'
$events
EVENTS_EOF
fi
'''
      : '';
  final body =
      '''
set -euo pipefail
events=""
for arg in "\$@"; do
  case "\$arg" in
    --file-reporter=json:*) events="\${arg#--file-reporter=json:}" ;;
  esac
done
echo "Running tests with --test-randomize-ordering-seed=3949801806"
echo "SECRET_TOKEN console line"
$catBlock
exit $exitCode
''';
  return '#!/usr/bin/env bash\n$body';
}

void main() {
  late Directory repo;

  setUp(() {
    repo = Directory.systemTemp.createTempSync('timing_cli_');
    File(p.join(repo.path, '.fvmrc'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"flutter":"3.50.3"}');
    File(p.join(repo.path, 'test', '.coverage_all_files_test.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        "import 'package:ssb_runner/a.dart';\n"
        "import 'package:ssb_runner/b.dart';\n",
      );
    File(p.join(repo.path, 'test', 'a_test.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('void main() {}\n');
  });

  tearDown(() => repo.deleteSync(recursive: true));

  test('run-full-suite writes sanitized timing summary and analysis command updates it', () {
    final script = File(p.join(repo.path, 'fake_flutter.sh'))
      ..writeAsStringSync(
        _fakeFlutterScript(repoPath: repo.path, writeEvents: true, exitCode: 0),
      );
    Process.runSync('chmod', <String>['+x', script.path]);
    final environment = <String, String>{
      ...Platform.environment,
      'GITHUB_REPOSITORY': 'ssb/contest',
      'GITHUB_EVENT_NAME': 'push',
      'GITHUB_REF_NAME': 'main',
      'GITHUB_SHA': 'deadbeef',
      'GITHUB_RUN_ID': '77',
      'GITHUB_RUN_ATTEMPT': '1',
      'GITHUB_JOB': 'test-and-coverage',
      'TEST_TIMING_CONTAINER_IMAGE': 'ghcr.io/ssb/ci:22.04',
      'DEPS_CACHE_HIT': 'true',
      'NATIVE_CACHE_HIT': 'true',
    };
    final result = _runDart(<String>[
      'run-full-suite',
      '--repo',
      repo.path,
      '--result',
      'coverage/full-suite-result.json',
      '--timing-summary',
      'coverage/test-timing-summary.json',
      '--timing-markdown',
      'coverage/test-timing-summary.md',
      '--concurrency',
      '2',
      '--budget-seconds',
      '300',
      '--flutter',
      script.path,
      '--seed',
      '3949801806',
    ], environment: environment);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');

    final fullSuite =
        jsonDecode(
              File(p.join(repo.path, 'coverage', 'full-suite-result.json'))
                  .readAsStringSync(),
            )!
            as Map<String, Object?>;
    expect(fullSuite['exit_code'], 0);
    expect(fullSuite['random_seed'], '3949801806');
    expect(fullSuite['within_budget'], isTrue);
    final command = fullSuite['command']! as List<Object?>;
    expect(
      command.whereType<String>().any(
        (argument) => argument.startsWith('--file-reporter=json:'),
      ),
      isTrue,
    );

    final summaryFile = File(
      p.join(repo.path, 'coverage', 'test-timing-summary.json'),
    );
    final summary =
        jsonDecode(summaryFile.readAsStringSync())! as Map<String, Object?>;
    expect(summary['kind'], testTimingKind);
    expect(summary['schema_version'], testTimingSchemaVersion);
    final resultSection = summary['result']! as Map<String, Object?>;
    expect(resultSection['exit_code'], 0);
    expect(resultSection['random_seed'], '3949801806');
    expect(resultSection['test_files'], 1);
    expect(resultSection['tests_passed'], 1);
    expect(resultSection['tests_skipped'], 0);
    expect(resultSection['anchor_libraries'], 2);
    final identity = summary['identity']! as Map<String, Object?>;
    expect(identity['run_id'], '77');
    expect(identity['repository'], 'ssb/contest');
    expect(identity['container_image'], 'ghcr.io/ssb/ci:22.04');
    final resources = summary['resources']! as Map<String, Object?>;
    expect(resources['concurrency'], 2);
    final caches = summary['caches']! as Map<String, Object?>;
    expect(caches['deps_cache_hit'], isTrue);
    expect(caches['native_cache_hit'], isTrue);
    expect(caches['native_rebuild_detected'], isFalse);
    final observability = summary['observability']! as Map<String, Object?>;
    expect(observability['status'], timingObservabilityComplete);
    expect(observability['complete'], isTrue);
    final suite = summary['suite']! as Map<String, Object?>;
    final slowest = suite['slowest_files']! as List<Object?>;
    expect(slowest, hasLength(1));
    expect(
      (slowest.single! as Map<String, Object?>)['path'],
      'test/a_test.dart',
    );
    final encoded = jsonEncode(summary);
    expect(encoded, isNot(contains('SECRET_TOKEN')));
    expect(encoded, isNot(contains(repo.path)));
    final markdown = File(
      p.join(repo.path, 'coverage', 'test-timing-summary.md'),
    ).readAsStringSync();
    expect(markdown, contains('### Test timing'));
    expect(markdown, contains('test/a_test.dart'));
    expect(markdown, contains('Observability: complete'));

    final analysis = _runDart(<String>[
      'timing-record-analysis',
      '--repo',
      repo.path,
      '--duration-ms',
      '7250',
    ]);
    expect(
      analysis.exitCode,
      0,
      reason: '${analysis.stdout}\n${analysis.stderr}',
    );
    final updated =
        jsonDecode(summaryFile.readAsStringSync())! as Map<String, Object?>;
    final outside = updated['outside_timed_window']! as Map<String, Object?>;
    expect(outside['report_analysis_ms'], 7250);
    expect(
      File(p.join(repo.path, 'coverage', 'test-timing-summary.md'))
          .readAsStringSync(),
      contains('Report analysis (outside timed window): 7.25 s'),
    );

    final trend = _runDart(<String>[
      'timing-trend',
      '--repo',
      repo.path,
      '--input',
      'coverage/test-timing-summary.json',
      '--json',
    ]);
    expect(trend.exitCode, 0, reason: '${trend.stdout}\n${trend.stderr}');
    final report = jsonDecode(trend.stdout as String)! as Map<String, Object?>;
    final groups = report['groups']! as List<Object?>;
    expect(groups, hasLength(1));
    final group = groups.single! as Map<String, Object?>;
    expect(group['sample_count'], 1);
    expect(group['meets_targets'], isNull);
  });

  test(
    'failing exit still writes summary and missing events is unavailable',
    () {
      final script = File(p.join(repo.path, 'fake_flutter_fail.sh'))
        ..writeAsStringSync(
          _fakeFlutterScript(
            repoPath: repo.path,
            writeEvents: false,
            exitCode: 2,
          ),
        );
      Process.runSync('chmod', <String>['+x', script.path]);
      final result = _runDart(<String>[
        'run-full-suite',
        '--repo',
        repo.path,
        '--result',
        'coverage/full-suite-result.json',
        '--timing-summary',
        'coverage/test-timing-summary.json',
        '--timing-markdown',
        'coverage/test-timing-summary.md',
        '--budget-seconds',
        '300',
        '--flutter',
        script.path,
        '--seed',
        '990400982',
      ]);
      expect(result.exitCode, 2);

      final fullSuite =
          jsonDecode(
                File(p.join(repo.path, 'coverage', 'full-suite-result.json'))
                    .readAsStringSync(),
              )!
              as Map<String, Object?>;
      expect(fullSuite['exit_code'], 2);
      final summary =
          jsonDecode(
                File(p.join(repo.path, 'coverage', 'test-timing-summary.json'))
                    .readAsStringSync(),
              )!
              as Map<String, Object?>;
      final resultSection = summary['result']! as Map<String, Object?>;
      expect(resultSection['exit_code'], 2);
      expect(resultSection['within_budget'], isTrue);
      expect(resultSection['test_files'], isNull);
      final observability = summary['observability']! as Map<String, Object?>;
      expect(observability['status'], timingObservabilityUnavailable);
      expect(observability['complete'], isFalse);
      expect(observability['reasons'], contains('events_file_missing'));
      final markdown = File(
        p.join(repo.path, 'coverage', 'test-timing-summary.md'),
      ).readAsStringSync();
      expect(markdown, contains('Observability: unavailable'));
    },
  );

  test('summary write failure warns without changing the suite exit code', () {
    final script = File(p.join(repo.path, 'fake_flutter_ok.sh'))
      ..writeAsStringSync(
        _fakeFlutterScript(
          repoPath: repo.path,
          writeEvents: false,
          exitCode: 0,
        ),
      );
    Process.runSync('chmod', <String>['+x', script.path]);
    Directory(p.join(repo.path, 'coverage')).createSync();
    final result = _runDart(<String>[
      'run-full-suite',
      '--repo',
      repo.path,
      '--result',
      'coverage/full-suite-result.json',
      '--timing-summary',
      'coverage',
      '--timing-markdown',
      'coverage/test-timing-summary.md',
      '--budget-seconds',
      '300',
      '--flutter',
      script.path,
    ]);
    expect(result.exitCode, 0);
    expect('${result.stderr}', contains('::warning::'));
    expect(
      File(p.join(repo.path, 'coverage', 'full-suite-result.json'))
          .existsSync(),
      isTrue,
    );
  });
}
