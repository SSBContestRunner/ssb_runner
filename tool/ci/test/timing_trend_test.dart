import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/timing.dart';
import 'package:ssb_ci/src/timing_trend.dart';
import 'package:test/test.dart';

Map<String, Object?> _summary({
  required String runId,
  int attempt = 1,
  String event = 'push',
  String? ref = 'main',
  String generatedAt = '2026-12-01T00:00:00Z',
  int? durationMs = 120000,
  int budgetSeconds = 300,
  int? exitCode = 0,
  bool nativeRebuild = false,
  String observabilityStatus = timingObservabilityComplete,
  bool? observabilityComplete,
  String flutter = '3.50.3',
  String arch = 'x64',
  String cpu = 'CPU A',
  int nproc = 4,
  int memory = 16 * 1024 * 1024 * 1024,
  int concurrency = 4,
  List<String> coverage = const <String>[
    '--no-pub',
    '--coverage',
    '--branch-coverage',
  ],
  int? testFiles = 220,
  int? anchorLibraries = 482,
  bool? depsCacheHit = true,
  bool? nativeCacheHit = true,
  Object? seed = '3949801806',
}) => <String, Object?>{
  'schema_version': testTimingSchemaVersion,
  'kind': testTimingKind,
  'generated_at': generatedAt,
  'coverage_parameters': coverage,
  'identity': <String, Object?>{
    'run_id': runId,
    'run_attempt': '$attempt',
    'event': event,
    'ref': ref,
    'toolchain': <String, Object?>{'flutter': flutter, 'dart': '3.14.3'},
    'container_image': null,
    'container_digest': null,
  },
  'resources': <String, Object?>{
    'architecture': arch,
    'cpu_model': cpu,
    'nproc': nproc,
    'concurrency': concurrency,
    'memory_total_bytes': memory,
    'container_cpu': <String, Object?>{
      'status': 'unlimited',
      'quota_cores': null,
    },
    'container_memory': <String, Object?>{
      'status': 'unlimited',
      'limit_bytes': null,
    },
  },
  'caches': <String, Object?>{
    'deps_cache_hit': depsCacheHit,
    'native_cache_hit': nativeCacheHit,
    'native_rebuild_detected': nativeRebuild,
  },
  'result': <String, Object?>{
    'duration_ms': durationMs,
    'budget_seconds': budgetSeconds,
    'exit_code': exitCode,
    'random_seed': seed,
    'test_files': testFiles,
    'anchor_libraries': anchorLibraries,
  },
  'observability': <String, Object?>{
    'status': observabilityStatus,
    'complete':
        observabilityComplete ??
        (observabilityStatus == timingObservabilityComplete),
    'reasons': const <String>[],
  },
};

Map<String, Object?> _map(Object? value) => value! as Map<String, Object?>;

List<Object?> _list(Object? value) => value! as List<Object?>;

List<Map<String, Object?>> _groups(Map<String, Object?> report) =>
    _list(report['groups']).map(_map).toList(growable: false);

Map<String, Object?> _totals(Map<String, Object?> report) =>
    _map(report['totals']);

void main() {
  test('uses nearest-rank percentiles and the latest 20 samples', () {
    final summaries = <Map<String, Object?>>[
      // Five older samples fall outside the 20-sample window.
      for (var i = 0; i < 5; i++)
        _summary(
          runId: 'old-$i',
          generatedAt:
              '2026-11-${(i + 1).toString().padLeft(2, '0')}T00:00:00Z',
          durationMs: 5000,
        ),
      // Twenty recent samples: 10s, 20s, ..., 200s.
      for (var i = 1; i <= 20; i++)
        _summary(
          runId: 'new-$i',
          generatedAt: '2026-12-${i.toString().padLeft(2, '0')}T00:00:00Z',
          durationMs: i * 10000,
        ),
    ];
    final report = buildTimingTrendReport(summaries);
    final group = _groups(report).single;

    expect(group['eligible_count'], 25);
    expect(group['sample_count'], 20);
    expect(group['p50_ms'], 100000);
    expect(group['p95_ms'], 190000);
    expect(group['max_ms'], 200000);
    expect(group['min_ms'], 10000);
    expect(group['over_budget_count'], 0);
    expect(group['meets_targets'], isTrue);
    final samples = _list(group['samples']).map(_map);
    expect(samples.first['run_id'], 'new-1');
    expect(samples.last['run_id'], 'new-20');
    final excluded = _map(group['excluded']);
    expect(excluded['older_than_window'], 5);
    expect(_map(_totals(report)['excluded'])['older_than_window'], 5);
  });

  test(
    'does not judge targets below 20 samples and counts over-budget runs',
    () {
      final summaries = <Map<String, Object?>>[
        for (var i = 0; i < 4; i++)
          _summary(
            runId: 'run-$i',
            generatedAt: '2026-12-0${i + 1}T00:00:00Z',
            durationMs: i == 3 ? 310000 : 120000,
          ),
      ];
      final report = buildTimingTrendReport(summaries);
      final group = _groups(report).single;

      expect(group['sample_count'], 4);
      expect(group['meets_targets'], isNull);
      expect(group['over_budget_count'], 1);
      expect(group['max_ms'], 310000);
      final markdown = renderTimingTrendMarkdown(report);
      expect(markdown, contains('not evaluated (insufficient samples)'));
      expect(markdown, contains('Over budget: 1 of 4'));
    },
  );

  test('reports a target miss once 20 reliable samples exist', () {
    final summaries = <Map<String, Object?>>[
      for (var i = 1; i <= 20; i++)
        _summary(
          runId: 'run-$i',
          generatedAt: '2026-12-${i.toString().padLeft(2, '0')}T00:00:00Z',
          durationMs: 220000 + i * 1000,
        ),
    ];
    final report = buildTimingTrendReport(summaries);
    final group = _groups(report).single;
    expect(group['meets_targets'], isFalse);
    expect(renderTimingTrendMarkdown(report), contains('not met'));
  });

  test(
    'keeps first attempt, separates reruns and never overwrites failures',
    () {
      final summaries = <Map<String, Object?>>[
        _summary(runId: 'failed-run', durationMs: 50000, exitCode: 1),
        _summary(
          runId: 'failed-run',
          attempt: 2,
          generatedAt: '2026-12-01T01:00:00Z',
          durationMs: 30000,
        ),
        _summary(
          runId: 'rerun-only',
          attempt: 2,
          generatedAt: '2026-12-02T00:00:00Z',
          durationMs: 60000,
        ),
        _summary(
          runId: 'good-run',
          generatedAt: '2026-12-03T00:00:00Z',
          durationMs: 90000,
        ),
        _summary(
          runId: 'good-run',
          generatedAt: '2026-12-03T00:01:00Z',
          durationMs: 91000,
        ),
      ];
      final report = buildTimingTrendReport(summaries);
      final totals = _totals(report);
      final group = _groups(report).single;
      final samples = _list(group['samples']).map(_map);
      expect(samples.map((sample) => sample['run_id']), <String>['good-run']);
      expect(group['sample_count'], 1);
      final excluded = _map(totals['excluded']);
      expect(excluded['test_failed'], 1);
      expect(excluded['first_attempt_missing'], 1);
      expect(totals['duplicate_attempts_ignored'], 1);
      final reruns = _list(report['reruns']).map(_map);
      expect(reruns, hasLength(2));
      expect(
        reruns.map((rerun) => '${rerun['run_id']}#${rerun['attempt']}'),
        containsAll(<String>['failed-run#2', 'rerun-only#2']),
      );
      final markdown = renderTimingTrendMarkdown(report);
      expect(markdown, contains('Reruns (separate from samples)'));
      expect(markdown, contains('run `failed-run` attempt 2'));
    },
  );

  test('classifies failures, cancellations, native rebuilds and missing observations', () {
    final summaries = <Map<String, Object?>>[
      _summary(runId: 'ok-1', durationMs: 100000),
      _summary(
        runId: 'failed',
        generatedAt: '2026-12-02T00:00:00Z',
        exitCode: 1,
      ),
      _summary(
        runId: 'cancelled-sigint',
        generatedAt: '2026-12-03T00:00:00Z',
        exitCode: 130,
      ),
      _summary(
        runId: 'cancelled-term',
        generatedAt: '2026-12-04T00:00:00Z',
        exitCode: 143,
      ),
      _summary(
        runId: 'rebuilt',
        generatedAt: '2026-12-05T00:00:00Z',
        nativeRebuild: true,
      ),
      _summary(
        runId: 'missing-obs',
        generatedAt: '2026-12-06T00:00:00Z',
        observabilityStatus: timingObservabilityUnavailable,
        observabilityComplete: false,
      ),
      _summary(
        runId: 'partial-obs',
        generatedAt: '2026-12-07T00:00:00Z',
        observabilityStatus: timingObservabilityPartial,
        observabilityComplete: false,
      ),
      _summary(
        runId: 'missing-duration',
        generatedAt: '2026-12-08T00:00:00Z',
        durationMs: null,
      ),
      _summary(
        runId: 'missing-exit',
        generatedAt: '2026-12-09T00:00:00Z',
        exitCode: null,
      ),
    ];
    final report = buildTimingTrendReport(summaries);
    final totals = _totals(report);
    final excluded = _map(totals['excluded']);
    expect(excluded['test_failed'], 1);
    expect(excluded['cancelled'], 2);
    expect(excluded['native_rebuild'], 1);
    expect(excluded['missing_observation'], 1);
    expect(excluded['incomplete_observation'], 1);
    expect(excluded['missing_fields'], 2);
    expect(totals['samples'], 1);
    final group = _groups(report).single;
    expect(group['sample_count'], 1);
    expect(_map(group['excluded'])['cancelled'], 2);
  });

  test('separates groups by event, platform, toolchain and parameters', () {
    final summaries = <Map<String, Object?>>[
      _summary(runId: 'base-main'),
      _summary(
        runId: 'base-dev',
        ref: 'dev',
        generatedAt: '2026-12-02T00:00:00Z',
      ),
      _summary(
        runId: 'pr',
        event: 'pull_request',
        ref: null,
        generatedAt: '2026-12-03T00:00:00Z',
      ),
      _summary(
        runId: 'merge-queue',
        event: 'merge_group',
        ref: null,
        generatedAt: '2026-12-04T00:00:00Z',
      ),
      _summary(
        runId: 'arm',
        arch: 'ARM64',
        generatedAt: '2026-12-05T00:00:00Z',
      ),
      _summary(
        runId: 'new-flutter',
        flutter: '3.51.0',
        generatedAt: '2026-12-06T00:00:00Z',
      ),
      _summary(
        runId: 'other-concurrency',
        concurrency: 2,
        generatedAt: '2026-12-07T00:00:00Z',
      ),
      _summary(
        runId: 'other-coverage',
        coverage: const <String>['--coverage'],
        generatedAt: '2026-12-08T00:00:00Z',
      ),
    ];
    final report = buildTimingTrendReport(summaries);
    final groups = _groups(report);
    expect(groups, hasLength(8));
    final baselineGroups = groups
        .where((group) => group['baseline'] == true)
        .toList();
    expect(baselineGroups, hasLength(5));
    for (final group in baselineGroups) {
      expect(_map(group['group'])['event'], 'push');
      expect(_map(group['group'])['ref'], 'main');
    }
    final nonBaseline = groups.where((group) => group['baseline'] == false);
    expect(nonBaseline, hasLength(3));
    expect(
      nonBaseline.map((group) => _map(group['group'])['event']).toSet(),
      <Object?>{'push', 'pull_request', 'merge_group'},
    );
  });

  test(
    'annotates CPU, cache and suite-size changes between consecutive samples',
    () {
      final summaries = <Map<String, Object?>>[
        _summary(runId: 'run-1', durationMs: 100000),
        _summary(
          runId: 'run-2',
          generatedAt: '2026-12-02T00:00:00Z',
          durationMs: 101000,
          cpu: 'CPU B',
          depsCacheHit: false,
          testFiles: 225,
        ),
      ];
      final report = buildTimingTrendReport(summaries);
      final group = _groups(report).single;
      final annotations = _list(group['annotations']).map(_map);
      final changes = annotations.map((entry) => entry['change']).toSet();
      expect(
        changes,
        containsAll(<String>['cpu_model', 'deps_cache_hit', 'suite_size']),
      );
      expect(renderTimingTrendMarkdown(report), contains('deps_cache_hit'));
    },
  );

  test('loads valid summaries from directories and counts issues', () {
    final dir = Directory.systemTemp.createTempSync('timing_trend_input_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final nested = Directory(p.join(dir.path, 'nested'))..createSync();
    File(p.join(dir.path, 'valid.json'))
        .writeAsStringSync(jsonEncode(_summary(runId: 'run-1')));
    File(p.join(dir.path, 'invalid.json')).writeAsStringSync('{not json');
    File(p.join(nested.path, 'other.json')).writeAsStringSync(
      jsonEncode(<String, Object?>{'kind': 'something_else'}),
    );
    File(p.join(nested.path, 'old-schema.json')).writeAsStringSync(
      jsonEncode(<String, Object?>{
        'kind': testTimingKind,
        'schema_version': 99,
      }),
    );

    final loaded = loadTimingTrendInput(<String>[dir.path]);
    expect(loaded.summaries, hasLength(1));
    expect(loaded.issueCounts['invalid_json'], 1);
    expect(loaded.issueCounts['unsupported_kind'], 1);
    expect(loaded.issueCounts['unsupported_schema_version'], 1);
    final report = buildTimingTrendReport(
      loaded.summaries,
      inputIssues: loaded.issueCounts,
    );
    expect(_totals(report)['input_issues'], loaded.issueCounts);
  });
}
