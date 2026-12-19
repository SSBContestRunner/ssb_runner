import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/timing.dart';
import 'package:ssb_ci/src/timing_environment.dart';
import 'package:test/test.dart';

String _event(Map<String, Object?> event) => jsonEncode(event);

Map<String, Object?> _map(Object? value) => value! as Map<String, Object?>;

void main() {
  group('parseReporterEventsFile', () {
    late Directory repo;

    setUp(() {
      repo = Directory.systemTemp.createTempSync('timing_parser_');
    });

    tearDown(() {
      repo.deleteSync(recursive: true);
    });

    Future<ReporterTiming> parseLines(List<String> lines) {
      File(p.join(repo.path, 'events.json'))
          .writeAsStringSync('${lines.join('\n')}\n');
      return parseReporterEventsFile(
        p.join(repo.path, 'events.json'),
        repoRoot: repo.path,
      );
    }

    test(
      'aggregates interleaved suites, loading, hidden and skipped events',
      () async {
        final absA = p.join(repo.path, 'test', 'a_test.dart');
        final absAnchor = p.join(repo.path, coverageAnchorTestPath);
        final timing = await parseLines(<String>[
          // Both event types are emitted by test_core's JSON reporter.
          _event(<String, Object?>{'type': 'allSuites', 'count': 3, 'time': 4}),
          _event(<String, Object?>{'type': 'debug', 'suiteID': 0}),
          _event(<String, Object?>{'type': 'start', 'time': 0}),
          _event(<String, Object?>{
            'type': 'suite',
            'time': 5,
            'suite': <String, Object?>{'id': 0, 'platform': 'vm', 'path': absA},
          }),
          _event(<String, Object?>{
            'type': 'suite',
            'time': 8,
            'suite': <String, Object?>{'id': 1, 'path': 'test/b_test.dart'},
          }),
          _event(<String, Object?>{
            'type': 'suite',
            'time': 9,
            'suite': <String, Object?>{'id': 2, 'path': absAnchor},
          }),
          _event(<String, Object?>{
            'type': 'group',
            'time': 12,
            'group': <String, Object?>{'id': 0, 'suiteID': 0, 'name': ''},
          }),
          _event(<String, Object?>{
            'type': 'testStart',
            'time': 20,
            'test': <String, Object?>{
              'id': 1,
              'suiteID': 0,
              'name': 'loading $absA',
            },
          }),
          _event(<String, Object?>{
            'type': 'testDone',
            'time': 70,
            'testID': 1,
            'result': 'success',
            'hidden': true,
            'skipped': false,
          }),
          _event(<String, Object?>{
            'type': 'testStart',
            'time': 100,
            'test': <String, Object?>{'id': 2, 'suiteID': 0, 'name': 'first'},
          }),
          _event(<String, Object?>{
            'type': 'testStart',
            'time': 110,
            'test': <String, Object?>{'id': 3, 'suiteID': 1, 'name': 'second'},
          }),
          _event(<String, Object?>{
            'type': 'print',
            'time': 120,
            'testID': 2,
            'message': 'SECRET_TOKEN=do-not-store',
          }),
          _event(<String, Object?>{
            'type': 'error',
            'time': 121,
            'testID': 2,
            'error': 'SECRET_TOKEN=error-message',
          }),
          _event(<String, Object?>{
            'type': 'testDone',
            'time': 210,
            'testID': 3,
            'result': 'success',
            'hidden': false,
            'skipped': false,
          }),
          _event(<String, Object?>{
            'type': 'testDone',
            'time': 360,
            'testID': 2,
            'result': 'success',
            'hidden': false,
            'skipped': false,
          }),
          _event(<String, Object?>{
            'type': 'testStart',
            'time': 370,
            'test': <String, Object?>{'id': 4, 'suiteID': 0, 'name': 'setup'},
          }),
          _event(<String, Object?>{
            'type': 'testDone',
            'time': 380,
            'testID': 4,
            'result': 'success',
            'hidden': true,
            'skipped': false,
          }),
          _event(<String, Object?>{
            'type': 'testStart',
            'time': 390,
            'test': <String, Object?>{'id': 5, 'suiteID': 1, 'name': 'skipped'},
          }),
          _event(<String, Object?>{
            'type': 'testDone',
            'time': 400,
            'testID': 5,
            'result': 'success',
            'hidden': false,
            'skipped': true,
          }),
          _event(<String, Object?>{
            'type': 'testStart',
            'time': 400,
            'test': <String, Object?>{
              'id': 6,
              'suiteID': 2,
              'name': 'loading $absAnchor',
            },
          }),
          _event(<String, Object?>{
            'type': 'testDone',
            'time': 410,
            'testID': 6,
            'result': 'success',
            'hidden': true,
            'skipped': false,
          }),
          _event(<String, Object?>{
            'type': 'done',
            'time': 500,
            'success': true,
          }),
        ]);

        expect(timing.status, timingObservabilityComplete);
        expect(timing.reasons, isEmpty);
        expect(timing.unknownEvents, 0);
        expect(timing.testFiles, 2);
        expect(timing.passed, 2);
        expect(timing.failed, 0);
        expect(timing.skipped, 1);
        expect(timing.hiddenEvents, 1);
        expect(timing.loadingEvents, 2);
        expect(timing.incompletePairs, 0);
        expect(timing.doneSeen, isTrue);
        expect(timing.doneSuccess, isTrue);
        expect(timing.executionSpanMs, 390);
        expect(timing.files.map((file) => file.path), <String?>[
          'test/a_test.dart',
          'test/b_test.dart',
        ]);
        final a = timing.files[0];
        expect(a.spanMs, 360);
        expect(a.testTimeMs, 260);
        expect(a.loadingMs, 50);
        expect(a.tests, 1);
        final b = timing.files[1];
        expect(b.spanMs, 290);
        expect(b.testTimeMs, 110);
        expect(b.skipped, 1);
        expect(b.tests, 2);
        expect(timing.slowestFiles.map((file) => file.path), <String?>[
          'test/a_test.dart',
          'test/b_test.dart',
        ]);

        final summary = buildTestTimingSummary(
          generatedAt: '2026-12-19T00:00:00Z',
          identity: <String, Object?>{'run_id': '1'},
          resources: <String, Object?>{'architecture': 'x64'},
          caches: <String, Object?>{'native_rebuild_detected': false},
          durationMs: 1234,
          budgetSeconds: 300,
          exitCode: 0,
          randomSeed: '123',
          reporter: timing,
          extraReasons: const <String>[],
          anchorLibraries: 482,
          reportAnalysisMs: null,
        );
        final encoded = jsonEncode(summary);
        expect(encoded, isNot(contains('SECRET_TOKEN')));
        expect(encoded, isNot(contains(repo.path)));
        expect(encoded, isNot(contains(absA)));
      },
    );

    test(
      'records truncation, missing fields and unknown events as partial',
      () async {
        File(p.join(repo.path, 'events.json')).writeAsStringSync(
          <String>[
            _event(<String, Object?>{'type': 'mystery', 'time': 1}),
            _event(<String, Object?>{
              'type': 'testStart',
              'time': 2,
              'test': <String, Object?>{'id': 1, 'name': 'missing suite'},
            }),
            _event(<String, Object?>{
              'type': 'testDone',
              'time': 3,
              'testID': 2,
              'result': 'success',
              'hidden': false,
              'skipped': false,
            }),
            'not json at all',
            '{"type":"testDone","testID":',
          ].join('\n'),
        );
        final timing = await parseReporterEventsFile(
          p.join(repo.path, 'events.json'),
          repoRoot: repo.path,
        );

        expect(timing.status, timingObservabilityPartial);
        expect(timing.unknownEvents, 1);
        expect(timing.malformedLines, 2);
        expect(timing.incompletePairs, 1);
        expect(
          timing.reasons,
          containsAll(<String>[
            'unknown_event_type',
            'missing_fields',
            'unmatched_test_done',
            'malformed_event_line',
            'truncated_event_tail',
            'missing_done_event',
          ]),
        );
      },
    );

    test('marks a path outside the repository as null', () async {
      final timing = await parseLines(<String>[
        _event(<String, Object?>{
          'type': 'suite',
          'time': 1,
          'suite': <String, Object?>{
            'id': 0,
            'path': '/elsewhere/test/outside_test.dart',
          },
        }),
        _event(<String, Object?>{
          'type': 'testStart',
          'time': 2,
          'test': <String, Object?>{'id': 1, 'suiteID': 0, 'name': 'case'},
        }),
        _event(<String, Object?>{
          'type': 'testDone',
          'time': 4,
          'testID': 1,
          'result': 'success',
          'hidden': false,
          'skipped': false,
        }),
        _event(<String, Object?>{'type': 'done', 'time': 5, 'success': true}),
      ]);

      expect(timing.status, timingObservabilityPartial);
      expect(timing.reasons, contains('suite_path_outside_repo'));
      expect(timing.files.single.path, isNull);
      expect(timing.testFiles, 0);
    });

    test('missing or empty files are unavailable with a reason', () async {
      final missing = await parseReporterEventsFile(
        p.join(repo.path, 'absent.json'),
        repoRoot: repo.path,
      );
      expect(missing.status, timingObservabilityUnavailable);
      expect(missing.reasons, <String>['events_file_missing']);

      final emptyPath = p.join(repo.path, 'empty.json');
      File(emptyPath).writeAsStringSync('');
      final empty = await parseReporterEventsFile(
        emptyPath,
        repoRoot: repo.path,
      );
      expect(empty.status, timingObservabilityUnavailable);
      expect(empty.reasons, contains('events_file_empty'));
    });
  });

  group('timing environment', () {
    late Directory repo;

    setUp(() {
      repo = Directory.systemTemp.createTempSync('timing_env_');
    });

    tearDown(() {
      repo.deleteSync(recursive: true);
    });

    test('collects identity, resources and cgroup limits', () {
      final files = <String, String>{
        p.join(repo.path, '.fvmrc'): '{"flutter":"3.50.3"}',
        '/proc/cpuinfo': 'processor : 0\nmodel name : Test CPU 9000\n',
        '/proc/meminfo': 'MemTotal:       16384 kB\n',
        '/sys/fs/cgroup/cpu.max': '200000 100000\n',
        '/sys/fs/cgroup/memory.max': 'max\n',
      };
      final probe = TimingHostProbe(
        readText: (path) => files[path],
        runCommand: (executable, arguments) {
          if (executable == 'nproc') return '4\n';
          if (executable == 'uname') return 'x86_64\n';
          return null;
        },
        processorCount: () => 8,
        dartVersion: () => '3.14.3',
      );
      final snapshot = collectTimingEnvironment(
        repoRoot: repo.path,
        environment: <String, String>{
          'GITHUB_REPOSITORY': 'ssb/contest',
          'GITHUB_EVENT_NAME': 'push',
          'GITHUB_REF_NAME': 'main',
          'GITHUB_SHA': 'abc123',
          'GITHUB_RUN_ID': '42',
          'GITHUB_RUN_ATTEMPT': '1',
          'GITHUB_JOB': 'test-and-coverage',
          'TEST_TIMING_CONTAINER_IMAGE': 'ghcr.io/ssb/ci:22.04',
          'TEST_TIMING_CONTAINER_DIGEST': 'sha256:deadbeef',
        },
        concurrency: 4,
        probe: probe,
      );

      expect(snapshot.identity['repository'], 'ssb/contest');
      expect(snapshot.identity['event'], 'push');
      expect(snapshot.identity['ref'], 'main');
      expect(snapshot.identity['commit_sha'], 'abc123');
      expect(snapshot.identity['run_id'], '42');
      expect(snapshot.identity['run_attempt'], '1');
      expect(snapshot.identity['job'], 'test-and-coverage');
      expect(snapshot.identity['container_image'], 'ghcr.io/ssb/ci:22.04');
      expect(snapshot.identity['container_digest'], 'sha256:deadbeef');
      expect(snapshot.identity['toolchain'], <String, Object?>{
        'flutter': '3.50.3',
        'dart': '3.14.3',
      });
      expect(snapshot.resources['architecture'], 'x86_64');
      expect(snapshot.resources['cpu_model'], 'Test CPU 9000');
      expect(snapshot.resources['nproc'], 4);
      expect(snapshot.resources['concurrency'], 4);
      expect(snapshot.resources['memory_total_bytes'], 16384 * 1024);
      expect(snapshot.resources['container_cpu'], <String, Object?>{
        'status': 'limited',
        'quota_cores': 2.0,
      });
      expect(snapshot.resources['container_memory'], <String, Object?>{
        'status': 'unlimited',
        'limit_bytes': null,
      });
    });

    test('distinguishes unlimited and unreadable cgroup limits', () {
      final files = <String, String>{
        '/sys/fs/cgroup/cpu/cpu.cfs_quota_us': '-1\n',
        '/sys/fs/cgroup/cpu/cpu.cfs_period_us': '100000\n',
        '/sys/fs/cgroup/memory/memory.limit_in_bytes': '9223372036854771712\n',
      };
      final probe = TimingHostProbe(
        readText: (path) => files[path],
        runCommand: (executable, arguments) => null,
        processorCount: () => 2,
        dartVersion: () => '3.14.3',
      );
      final snapshot = collectTimingEnvironment(
        repoRoot: repo.path,
        environment: const <String, String>{},
        concurrency: null,
        probe: probe,
      );

      expect(snapshot.identity['toolchain'], <String, Object?>{
        'flutter': null,
        'dart': '3.14.3',
      });
      expect(snapshot.resources['concurrency'], 2);
      expect(snapshot.resources['container_cpu'], <String, Object?>{
        'status': 'unlimited',
        'quota_cores': null,
      });
      expect(snapshot.resources['container_memory'], <String, Object?>{
        'status': 'unlimited',
        'limit_bytes': null,
      });

      final unreadable = collectTimingEnvironment(
        repoRoot: repo.path,
        environment: const <String, String>{},
        concurrency: 1,
        probe: TimingHostProbe(
          readText: (path) => null,
          runCommand: (executable, arguments) => null,
          processorCount: () => 2,
          dartVersion: () => '3.14.3',
        ),
      );
      expect(unreadable.resources['container_cpu'], <String, Object?>{
        'status': 'unavailable',
        'quota_cores': null,
        'reason': 'cgroup_cpu_limit_not_found',
      });
      expect(unreadable.resources['container_memory'], <String, Object?>{
        'status': 'unavailable',
        'limit_bytes': null,
        'reason': 'cgroup_memory_limit_not_found',
      });
    });

    test('handles malformed cgroup values and v1 limited values', () {
      final malformed = TimingHostProbe(
        readText: (path) {
          if (path == '/sys/fs/cgroup/cpu.max') return 'garbage\n';
          if (path == '/sys/fs/cgroup/memory.max') return 'nope\n';
          return null;
        },
        runCommand: (executable, arguments) => null,
        processorCount: () => 1,
        dartVersion: () => '3.14.3',
      );
      final malformedSnapshot = collectTimingEnvironment(
        repoRoot: repo.path,
        environment: const <String, String>{},
        concurrency: 1,
        probe: malformed,
      );
      expect(
        _map(malformedSnapshot.resources['container_cpu'])['reason'],
        'malformed_cgroup_v2_cpu_max',
      );
      expect(
        _map(malformedSnapshot.resources['container_memory'])['reason'],
        'malformed_cgroup_v2_memory_max',
      );

      final v1 = TimingHostProbe(
        readText: (path) {
          if (path == '/sys/fs/cgroup/cpu/cpu.cfs_quota_us') return '150000\n';
          if (path == '/sys/fs/cgroup/cpu/cpu.cfs_period_us') {
            return '100000\n';
          }
          if (path == '/sys/fs/cgroup/memory/memory.limit_in_bytes') {
            return '1073741824\n';
          }
          return null;
        },
        runCommand: (executable, arguments) => null,
        processorCount: () => 1,
        dartVersion: () => '3.14.3',
      );
      final v1Snapshot = collectTimingEnvironment(
        repoRoot: repo.path,
        environment: const <String, String>{},
        concurrency: 1,
        probe: v1,
      );
      expect(v1Snapshot.resources['container_cpu'], <String, Object?>{
        'status': 'limited',
        'quota_cores': 1.5,
      });
      expect(v1Snapshot.resources['container_memory'], <String, Object?>{
        'status': 'limited',
        'limit_bytes': 1073741824,
      });
    });

    test('builds cache flags and sanitizes paths', () {
      final caches = buildTimingCaches(
        repoRoot: repo.path,
        environment: const <String, String>{
          'DEPS_CACHE_HIT': 'true',
          'NATIVE_CACHE_HIT': '',
        },
        nativeRebuildDetected: true,
        changedNativeRecords: <String>[
          'test/file.dart',
          p.join(repo.path, 'lib', 'a.dart'),
          '/outside/secret/path.dart',
        ],
        staleInputs: <String>['env:PATH', '../outside.txt', 'lib/b.dart'],
      );
      expect(caches['deps_cache_hit'], isTrue);
      expect(caches['native_cache_hit'], isFalse);
      expect(caches['native_rebuild_detected'], isTrue);
      expect(caches['changed_native_records'], <String>[
        'lib/a.dart',
        'test/file.dart',
      ]);
      expect(caches['stale_inputs'], <String>['env:PATH', 'lib/b.dart']);

      final absent = buildTimingCaches(
        repoRoot: repo.path,
        environment: const <String, String>{},
        nativeRebuildDetected: false,
        changedNativeRecords: const <String>[],
        staleInputs: const <String>[],
      );
      expect(absent['deps_cache_hit'], isNull);
      expect(absent['native_cache_hit'], isNull);
    });
  });

  group('timing summary', () {
    test('renders result, stages, annotations and outside-window time', () {
      const reporter = ReporterTiming(
        status: timingObservabilityComplete,
        reasons: <String>[],
        files: <FileTiming>[
          FileTiming(
            path: 'test/slow_test.dart',
            spanMs: 29200,
            testTimeMs: 12000,
            loadingMs: 100,
            tests: 42,
            passed: 40,
            failed: 1,
            skipped: 1,
            hidden: 2,
            loading: 1,
            incompletePairs: 0,
          ),
        ],
        eventsTotal: 1234,
        unknownEvents: 0,
        malformedLines: 0,
        incompletePairs: 0,
        testFiles: 220,
        passed: 2145,
        failed: 0,
        skipped: 0,
        hiddenEvents: 5,
        loadingEvents: 220,
        firstEventMs: 10,
        lastEventMs: 240000,
        executionStartMs: 1000,
        executionEndMs: 239000,
        doneSeen: true,
        doneSuccess: true,
      );
      final summary = buildTestTimingSummary(
        generatedAt: '2026-12-19T00:00:00Z',
        identity: <String, Object?>{'run_id': '42'},
        resources: <String, Object?>{
          'architecture': 'x64',
          'cpu_model': 'Test CPU',
          'nproc': 4,
          'concurrency': 4,
          'memory_total_bytes': 16 * 1024 * 1024 * 1024,
          'container_cpu': <String, Object?>{
            'status': 'unlimited',
            'quota_cores': null,
          },
          'container_memory': <String, Object?>{
            'status': 'limited',
            'limit_bytes': 8 * 1024 * 1024 * 1024,
          },
        },
        caches: <String, Object?>{
          'deps_cache_hit': true,
          'native_cache_hit': true,
          'native_rebuild_detected': false,
        },
        durationMs: 243280,
        budgetSeconds: 300,
        exitCode: 0,
        randomSeed: '3949801806',
        reporter: reporter,
        extraReasons: const <String>[],
        anchorLibraries: 482,
        reportAnalysisMs: null,
        coverageParameters: const <String>['--coverage', '--branch-coverage'],
      );

      final result = _map(summary['result']);
      expect(result['budget_remaining_ms'], 56720);
      expect(result['within_budget'], isTrue);
      expect(result['test_files'], 220);
      expect(result['anchor_libraries'], 482);
      final stages = _map(summary['stages']);
      expect(stages['startup_ms'], isNull);
      expect(stages['teardown_ms'], isNull);
      expect(stages['test_execution_ms'], 238000);
      final observability = _map(summary['observability']);
      expect(observability['status'], timingObservabilityComplete);
      expect(observability['complete'], isTrue);

      var markdown = renderTimingSummaryMarkdown(summary);
      expect(markdown, contains('Total duration: 243.28 s'));
      expect(markdown, contains('remaining: 56.72 s'));
      expect(markdown, contains('Random seed: `3949801806`'));
      expect(markdown, contains('Observability: complete'));
      expect(markdown, contains('`test/slow_test.dart`'));
      expect(
        markdown,
        contains('Report analysis (outside timed window): unavailable'),
      );

      final updated = withReportAnalysisMs(summary, 7250);
      expect(_map(updated['outside_timed_window'])['report_analysis_ms'], 7250);
      markdown = renderTimingSummaryMarkdown(updated);
      expect(
        markdown,
        contains('Report analysis (outside timed window): 7.25 s'),
      );
    });

    test('keeps unavailable metrics null and records the reason', () {
      final summary = buildTestTimingSummary(
        generatedAt: '2026-12-19T00:00:00Z',
        identity: <String, Object?>{},
        resources: <String, Object?>{},
        caches: <String, Object?>{},
        durationMs: 300001,
        budgetSeconds: 300,
        exitCode: 1,
        randomSeed: null,
        reporter: ReporterTiming.unavailable('file_reporter_unavailable'),
        extraReasons: const <String>['reporter_temp_dir_not_writable'],
        anchorLibraries: null,
        reportAnalysisMs: null,
      );
      final result = _map(summary['result']);
      expect(result['within_budget'], isFalse);
      expect(result['budget_remaining_ms'], -1);
      expect(result['test_files'], isNull);
      expect(result['tests_passed'], isNull);
      expect(result['tests_failed'], isNull);
      expect(result['tests_skipped'], isNull);
      final suite = _map(summary['suite']);
      expect(suite['slowest_files'], isNull);
      expect(suite['files'], isNull);
      final observability = _map(summary['observability']);
      expect(observability['status'], timingObservabilityUnavailable);
      expect(observability['complete'], isFalse);
      expect(
        observability['reasons'],
        containsAll(<String>[
          'file_reporter_unavailable',
          'reporter_temp_dir_not_writable',
        ]),
      );
      final markdown = renderTimingSummaryMarkdown(summary);
      expect(markdown, contains('Observability: unavailable'));
      expect(markdown, contains('over budget'));
    });
  });
}
