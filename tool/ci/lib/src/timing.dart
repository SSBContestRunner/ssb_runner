import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Schema version of the independent test-timing summary artifact.
const int testTimingSchemaVersion = 1;

/// Marker written into timing summaries so trend tools can ignore other JSON.
const String testTimingKind = 'test_timing_summary';

const String timingObservabilityComplete = 'complete';
const String timingObservabilityPartial = 'partial';
const String timingObservabilityUnavailable = 'unavailable';

/// Maximum number of files listed as slowest in the summary and job summary.
const int maxSlowestFiles = 10;

/// Relative path of the generated coverage anchor test.
const String coverageAnchorTestPath = 'test/.coverage_all_files_test.dart';

/// Timing details aggregated from the package:test JSON file reporter.
class FileTiming {
  const new({
    required this.path,
    required this.spanMs,
    required this.testTimeMs,
    required this.loadingMs,
    required this.tests,
    required this.passed,
    required this.failed,
    required this.skipped,
    required this.hidden,
    required this.loading,
    required this.incompletePairs,
  });

  factory fromJson(Map<String, Object?> json) => FileTiming(
    path: json['path'] as String?,
    spanMs: (json['span_ms'] as num?)?.toInt(),
    testTimeMs: (json['test_time_ms'] as num?)?.toInt(),
    loadingMs: (json['loading_ms'] as num?)?.toInt(),
    tests: (json['tests'] as num?)?.toInt() ?? 0,
    passed: (json['passed'] as num?)?.toInt() ?? 0,
    failed: (json['failed'] as num?)?.toInt() ?? 0,
    skipped: (json['skipped'] as num?)?.toInt() ?? 0,
    hidden: (json['hidden'] as num?)?.toInt() ?? 0,
    loading: (json['loading_events'] as num?)?.toInt() ?? 0,
    incompletePairs: (json['incomplete_pairs'] as num?)?.toInt() ?? 0,
  );

  final String? path;
  final int? spanMs;
  final int? testTimeMs;
  final int? loadingMs;
  final int tests;
  final int passed;
  final int failed;
  final int skipped;
  final int hidden;
  final int loading;
  final int incompletePairs;

  Map<String, Object?> toJson() => <String, Object?>{
    'path': path,
    'span_ms': spanMs,
    'test_time_ms': testTimeMs,
    'loading_ms': loadingMs,
    'tests': tests,
    'passed': passed,
    'failed': failed,
    'skipped': skipped,
    'hidden': hidden,
    'loading_events': loading,
    'incomplete_pairs': incompletePairs,
  };

  Map<String, Object?> toSlowestJson() => <String, Object?>{
    'path': path,
    'span_ms': spanMs,
    'test_time_ms': testTimeMs,
    'loading_ms': loadingMs,
    'tests': tests,
    'passed': passed,
    'failed': failed,
    'skipped': skipped,
  };
}

/// Outcome of parsing one run's JSON reporter events.
class ReporterTiming {
  const new({
    required this.status,
    required this.reasons,
    required this.files,
    required this.eventsTotal,
    required this.unknownEvents,
    required this.malformedLines,
    required this.incompletePairs,
    required this.testFiles,
    required this.passed,
    required this.failed,
    required this.skipped,
    required this.hiddenEvents,
    required this.loadingEvents,
    required this.firstEventMs,
    required this.lastEventMs,
    required this.executionStartMs,
    required this.executionEndMs,
    required this.doneSeen,
    required this.doneSuccess,
  });

  factory unavailable(String reason) => ReporterTiming(
    status: timingObservabilityUnavailable,
    reasons: <String>[reason],
    files: const <FileTiming>[],
    eventsTotal: 0,
    unknownEvents: 0,
    malformedLines: 0,
    incompletePairs: 0,
    testFiles: 0,
    passed: 0,
    failed: 0,
    skipped: 0,
    hiddenEvents: 0,
    loadingEvents: 0,
    firstEventMs: null,
    lastEventMs: null,
    executionStartMs: null,
    executionEndMs: null,
    doneSeen: false,
    doneSuccess: null,
  );

  final String status;
  final List<String> reasons;
  final List<FileTiming> files;
  final int eventsTotal;
  final int unknownEvents;
  final int malformedLines;
  final int incompletePairs;
  final int testFiles;
  final int passed;
  final int failed;
  final int skipped;
  final int hiddenEvents;
  final int loadingEvents;
  final int? firstEventMs;
  final int? lastEventMs;
  final int? executionStartMs;
  final int? executionEndMs;
  final bool doneSeen;
  final bool? doneSuccess;

  bool get isUnavailable => status == timingObservabilityUnavailable;

  int? get executionSpanMs {
    final start = executionStartMs;
    final end = executionEndMs;
    if (start == null || end == null || end < start) {
      return null;
    }
    return end - start;
  }

  List<FileTiming> get slowestFiles {
    final sorted = List<FileTiming>.of(files)
      ..sort((a, b) {
        final aSpan = a.spanMs;
        final bSpan = b.spanMs;
        if (aSpan == null && bSpan == null) {
          return (a.path ?? '').compareTo(b.path ?? '');
        }
        if (aSpan == null) return 1;
        if (bSpan == null) return -1;
        final bySpan = bSpan.compareTo(aSpan);
        if (bySpan != 0) return bySpan;
        return (a.path ?? '').compareTo(b.path ?? '');
      });
    return sorted.take(maxSlowestFiles).toList(growable: false);
  }
}

/// Converts a reporter path to a normalized repository-relative POSIX path.
///
/// Returns null when the path is outside the repository so absolute machine
/// paths can never leak into the uploaded summary.
String? repoRelativePath(String repoRoot, String rawPath) {
  if (rawPath.isEmpty) {
    return null;
  }
  final normalizedRoot = p.normalize(p.absolute(repoRoot));
  if (p.isAbsolute(rawPath)) {
    final relative = p
        .relative(p.normalize(rawPath), from: normalizedRoot)
        .replaceAll(r'\', '/');
    if (relative == '..' || relative.startsWith('../')) {
      return null;
    }
    return relative;
  }
  final normalized = p.posix.normalize(rawPath.replaceAll(r'\', '/'));
  if (normalized == '..' || normalized.startsWith('../')) {
    return null;
  }
  return normalized;
}

/// Streams [eventsPath] produced by `--file-reporter=json:<path>`.
///
/// The parser deliberately stores only aggregate counts, timings and
/// repository-relative test paths. Test names, error messages, printed output
/// and arbitrary event fields are never retained in the returned model.
Future<ReporterTiming> parseReporterEventsFile(
  String eventsPath, {
  required String repoRoot,
}) async {
  final file = File(eventsPath);
  if (!file.existsSync()) {
    return ReporterTiming.unavailable('events_file_missing');
  }
  final accumulator = _ReporterAccumulator(repoRoot: repoRoot);
  var readFailed = false;
  try {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) {
        continue;
      }
      accumulator.addLine(line);
    }
  } on FileSystemException {
    readFailed = true;
  } on Object {
    readFailed = true;
  }
  if (readFailed) {
    accumulator.reasons.add(
      accumulator.eventsTotal == 0
          ? 'events_file_unreadable'
          : 'events_file_read_failed',
    );
  }
  return accumulator.build();
}

/// Builds the versioned timing summary artifact from one full-suite run.
Map<String, Object?> buildTestTimingSummary({
  required String generatedAt,
  required Map<String, Object?> identity,
  required Map<String, Object?> resources,
  required Map<String, Object?> caches,
  required int durationMs,
  required int budgetSeconds,
  required int exitCode,
  required String? randomSeed,
  required ReporterTiming reporter,
  required List<String> extraReasons,
  required int? anchorLibraries,
  required int? reportAnalysisMs,
  List<String> coverageParameters = const <String>[],
}) {
  final reasons = <String>{...reporter.reasons, ...extraReasons}.toList();
  final hasReporterFailure = extraReasons.any(
    (reason) =>
        reason == 'reporter_temp_dir_not_writable' ||
        reason == 'file_reporter_unavailable',
  );
  final status = hasReporterFailure
      ? timingObservabilityUnavailable
      : reporter.status;
  final unavailable = status == timingObservabilityUnavailable;
  final budgetMs = budgetSeconds * 1000;
  final suiteUnavailable = unavailable;
  final files = suiteUnavailable
      ? null
      : reporter.files.map((file) => file.toJson()).toList(growable: false);
  final slowest = suiteUnavailable
      ? null
      : reporter.slowestFiles
            .map((file) => file.toSlowestJson())
            .toList(growable: false);

  return <String, Object?>{
    'schema_version': testTimingSchemaVersion,
    'kind': testTimingKind,
    'generated_at': generatedAt,
    'coverage_parameters': coverageParameters,
    'identity': identity,
    'resources': resources,
    'caches': caches,
    'result': <String, Object?>{
      'duration_ms': durationMs,
      'budget_seconds': budgetSeconds,
      'budget_remaining_ms': budgetMs - durationMs,
      'within_budget': durationMs <= budgetMs,
      'exit_code': exitCode,
      'random_seed': randomSeed,
      'test_files': suiteUnavailable ? null : reporter.testFiles,
      'tests_passed': suiteUnavailable ? null : reporter.passed,
      'tests_failed': suiteUnavailable ? null : reporter.failed,
      'tests_skipped': suiteUnavailable ? null : reporter.skipped,
      'anchor_libraries': anchorLibraries,
    },
    'suite': <String, Object?>{
      'files': files,
      'slowest_files': slowest,
      'events_total': suiteUnavailable ? null : reporter.eventsTotal,
      'unknown_events': suiteUnavailable ? null : reporter.unknownEvents,
      'malformed_lines': suiteUnavailable ? null : reporter.malformedLines,
      'hidden_events': suiteUnavailable ? null : reporter.hiddenEvents,
      'loading_events': suiteUnavailable ? null : reporter.loadingEvents,
      'incomplete_pairs': suiteUnavailable ? null : reporter.incompletePairs,
      'done_seen': suiteUnavailable ? null : reporter.doneSeen,
      'done_success': suiteUnavailable ? null : reporter.doneSuccess,
    },
    'stages': <String, Object?>{
      'startup_ms': null,
      'test_execution_ms': suiteUnavailable ? null : reporter.executionSpanMs,
      'teardown_ms': null,
      'unmeasured_stages': const <String>['startup', 'teardown'],
      'reporter_first_event_ms': suiteUnavailable
          ? null
          : reporter.firstEventMs,
      'reporter_last_event_ms': suiteUnavailable ? null : reporter.lastEventMs,
      'note_code': 'reporter_file_read_after_process_exit',
      'teardown_includes': 'coverage collection, output drain and process exit',
    },
    'outside_timed_window': <String, Object?>{
      'report_analysis_ms': reportAnalysisMs,
    },
    'observability': <String, Object?>{
      'status': status,
      'complete': status == timingObservabilityComplete,
      'reasons': reasons,
      'events_total': unavailable ? null : reporter.eventsTotal,
      'unknown_events': unavailable ? null : reporter.unknownEvents,
      'malformed_lines': unavailable ? null : reporter.malformedLines,
      'incomplete_pairs': unavailable ? null : reporter.incompletePairs,
    },
  };
}

/// Returns a copy of [summary] with the outside-window report analysis time.
Map<String, Object?> withReportAnalysisMs(
  Map<String, Object?> summary,
  int durationMs,
) {
  final copy = <String, Object?>{...summary};
  final outside = summary['outside_timed_window'];
  final outsideMap = outside is Map<String, Object?>
      ? <String, Object?>{...outside}
      : <String, Object?>{};
  outsideMap['report_analysis_ms'] = durationMs;
  copy['outside_timed_window'] = outsideMap;
  return copy;
}

/// Renders the job-summary markdown for [summary].
String renderTimingSummaryMarkdown(Map<String, Object?> summary) {
  final buffer = StringBuffer()
    ..writeln('### Test timing')
    ..writeln();

  final result = _mapValue(summary['result']);
  if (result == null) {
    return '### Test timing\n\nTiming summary is incomplete.\n';
  }
  final durationMs = _intValue(result['duration_ms']);
  final budgetSeconds = _intValue(result['budget_seconds']);
  final remainingMs = _intValue(result['budget_remaining_ms']);
  final withinBudget = result['within_budget'] == true;
  final seed = result['random_seed'];

  if (durationMs != null) {
    final remaining = remainingMs == null
        ? 'unknown'
        : '${(remainingMs / 1000).toStringAsFixed(2)} s';
    buffer
      ..writeln(
        '- Total duration: ${(durationMs / 1000).toStringAsFixed(2)} s '
        '($durationMs ms), budget: ${budgetSeconds ?? 'unknown'} s, '
        'remaining: $remaining (${withinBudget ? 'within' : 'over'} budget)',
      )
      ..writeln('- Random seed: ${seed == null ? 'not reported' : '`$seed`'}')
      ..writeln(
        '- Tests: ${_scalar(result['test_files'])} files; '
        '${_scalar(result['tests_passed'])} passed, '
        '${_scalar(result['tests_failed'])} failed, '
        '${_scalar(result['tests_skipped'])} skipped; '
        'anchor libraries: ${_scalar(result['anchor_libraries'])}',
      );
  }

  final resources = _mapValue(summary['resources']);
  if (resources != null) {
    final containerCpu = _mapValue(resources['container_cpu']);
    final containerMemory = _mapValue(resources['container_memory']);
    buffer.writeln(
      '- Resources: arch ${_scalar(resources['architecture'])}, '
      'CPU ${_scalar(resources['cpu_model'])}, '
      'nproc ${_scalar(resources['nproc'])}, '
      'concurrency ${_scalar(resources['concurrency'])}, '
      'memory ${_formatBytes(_intValue(resources['memory_total_bytes']))}, '
      'container CPU ${_formatLimit(containerCpu, 'quota_cores', 'cores')}, '
      'container memory ${_formatLimit(containerMemory, 'limit_bytes', 'bytes')}',
    );
  }

  final caches = _mapValue(summary['caches']);
  if (caches != null) {
    buffer.writeln(
      '- Caches: dependencies ${_formatBool(caches['deps_cache_hit'])}, '
      'native ${_formatBool(caches['native_cache_hit'])}, '
      'native rebuild ${_formatBool(caches['native_rebuild_detected'])}',
    );
  }

  final observability = _mapValue(summary['observability']);
  if (observability != null) {
    final status = observability['status'];
    final reasons = observability['reasons'];
    final reasonText = reasons is List && reasons.isNotEmpty
        ? '; reasons: ${reasons.join(', ')}'
        : '';
    buffer.writeln(
      '- Observability: $status (events ${_scalar(observability['events_total'])}, '
      'unknown ${_scalar(observability['unknown_events'])}, '
      'malformed ${_scalar(observability['malformed_lines'])}, '
      'incomplete pairs ${_scalar(observability['incomplete_pairs'])})$reasonText',
    );
  }

  final stages = _mapValue(summary['stages']);
  if (stages != null) {
    final executionMs = _intValue(stages['test_execution_ms']);
    final teardownIncludes = stages['teardown_includes'];
    buffer.writeln(
      '- Stages: test execution '
      '${executionMs == null ? 'unavailable' : '${(executionMs / 1000).toStringAsFixed(2)} s'}; '
      'startup unavailable; teardown unavailable '
      '(${teardownIncludes ?? 'not separable'})',
    );
  }

  final outside = _mapValue(summary['outside_timed_window']);
  final reportAnalysisMs = _intValue(outside?['report_analysis_ms']);
  buffer.writeln(
    '- Report analysis (outside timed window): '
    '${reportAnalysisMs == null ? 'unavailable' : '${(reportAnalysisMs / 1000).toStringAsFixed(2)} s'}',
  );

  final suite = _mapValue(summary['suite']);
  final slowest = suite?['slowest_files'];
  if (slowest is List) {
    if (slowest.isEmpty) {
      buffer
        ..writeln()
        ..writeln('Slowest files: none recorded.');
    } else {
      buffer
        ..writeln()
        ..writeln('Slowest files:');
      var index = 1;
      for (final raw in slowest) {
        final file = _mapValue(raw);
        if (file == null) continue;
        final span = _intValue(file['span_ms']);
        final testTime = _intValue(file['test_time_ms']);
        final path = file['path'];
        buffer.writeln(
          '$index. `${path ?? 'unknown'}` — span '
          '${span == null ? 'unavailable' : '${(span / 1000).toStringAsFixed(2)} s'}, '
          'tests ${testTime == null ? 'unavailable' : '${(testTime / 1000).toStringAsFixed(2)} s'}, '
          '${_scalar(file['tests'])} cases',
        );
        index++;
      }
    }
  }
  return buffer.toString();
}

class _SuiteAccumulator {
  new(this.id, this.path);

  final int id;
  final String? path;
  int? earliestStartMs;
  int? latestEndMs;
  int testTimeMs = 0;
  int loadingMs = 0;
  int tests = 0;
  int passed = 0;
  int failed = 0;
  int skipped = 0;
  int hidden = 0;
  int loadingEvents = 0;

  bool get isAnchor {
    final normalized = path;
    return normalized != null &&
        normalized.replaceAll(r'\', '/') == coverageAnchorTestPath;
  }
}

class _OpenTest {
  const new({
    required this.suiteId,
    required this.startMs,
    required this.isLoading,
  });

  final int suiteId;
  final int startMs;
  final bool isLoading;
}

class _ReporterAccumulator {
  new({required this.repoRoot});

  final String repoRoot;
  final List<String> reasons = <String>[];
  final Map<int, _SuiteAccumulator> _suites = <int, _SuiteAccumulator>{};
  final Map<int, _OpenTest> _openTests = <int, _OpenTest>{};
  int eventsTotal = 0;
  int unknownEvents = 0;
  int malformedLines = 0;
  int incompletePairs = 0;
  int passed = 0;
  int failed = 0;
  int skipped = 0;
  int hiddenEvents = 0;
  int loadingEvents = 0;
  int? firstEventMs;
  int? lastEventMs;
  int? executionStartMs;
  int? executionEndMs;
  bool doneSeen = false;
  bool? doneSuccess;
  bool _lastLineMalformed = false;

  void addLine(String line) {
    final Map<String, Object?> event;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, Object?>) {
        _markMalformed();
        return;
      }
      event = decoded;
    } on FormatException {
      _markMalformed();
      return;
    }
    _lastLineMalformed = false;
    eventsTotal++;
    final type = event['type'];
    if (type is! String) {
      reasons.add('missing_fields');
      return;
    }
    final time = _intValue(event['time']);
    if (time == null) {
      // `debug` events are only emitted for debug runs and carry no time.
      if (type != 'debug') {
        reasons.add('missing_fields');
      }
    } else {
      firstEventMs = firstEventMs == null
          ? time
          : (time < firstEventMs! ? time : firstEventMs);
      lastEventMs = lastEventMs == null
          ? time
          : (time > lastEventMs! ? time : lastEventMs);
    }
    switch (type) {
      case 'suite':
        _addSuite(event);
      case 'testStart':
        _addTestStart(event, time);
      case 'testDone':
        _addTestDone(event, time);
      case 'done':
        _addDone(event);
      case 'start':
      case 'allSuites':
      case 'debug':
      case 'group':
      case 'error':
      case 'print':
        break;
      default:
        unknownEvents++;
        reasons.add('unknown_event_type');
    }
  }

  void _markMalformed() {
    malformedLines++;
    reasons.add('malformed_event_line');
    _lastLineMalformed = true;
  }

  void _addSuite(Map<String, Object?> event) {
    final suite = event['suite'];
    if (suite is! Map<String, Object?>) {
      reasons.add('missing_fields');
      return;
    }
    final id = _intValue(suite['id']);
    final rawPath = suite['path'];
    if (id == null || rawPath is! String) {
      reasons.add('missing_fields');
      return;
    }
    final relative = repoRelativePath(repoRoot, rawPath);
    if (relative == null) {
      reasons.add('suite_path_outside_repo');
    }
    _suites[id] = _SuiteAccumulator(id, relative);
  }

  void _addTestStart(Map<String, Object?> event, int? time) {
    final test = event['test'];
    if (test is! Map<String, Object?>) {
      reasons.add('missing_fields');
      return;
    }
    final id = _intValue(test['id']);
    final suiteId = _intValue(test['suiteID']);
    if (id == null || suiteId == null || time == null) {
      reasons.add('missing_fields');
      return;
    }
    if (_openTests.containsKey(id)) {
      reasons.add('duplicate_test_id');
    }
    final name = test['name'];
    final isLoading = name is String && name.startsWith('loading ');
    _openTests[id] = _OpenTest(
      suiteId: suiteId,
      startMs: time,
      isLoading: isLoading,
    );
    executionStartMs = executionStartMs == null
        ? time
        : (time < executionStartMs! ? time : executionStartMs);
    final suite = _suites[suiteId];
    if (suite == null) {
      _suites[suiteId] = _SuiteAccumulator(suiteId, null);
      reasons.add('unknown_suite_id');
    } else {
      suite.earliestStartMs = suite.earliestStartMs == null
          ? time
          : (time < suite.earliestStartMs! ? time : suite.earliestStartMs);
    }
  }

  void _addTestDone(Map<String, Object?> event, int? time) {
    final testId = _intValue(event['testID']);
    if (testId == null || time == null) {
      reasons.add('missing_fields');
      return;
    }
    final started = _openTests.remove(testId);
    if (started == null) {
      incompletePairs++;
      reasons.add('unmatched_test_done');
      return;
    }
    executionEndMs = executionEndMs == null
        ? time
        : (time > executionEndMs! ? time : executionEndMs);
    final suite = _suites[started.suiteId];
    if (suite == null) {
      incompletePairs++;
      reasons.add('unknown_suite_id');
      return;
    }
    suite.latestEndMs = suite.latestEndMs == null
        ? time
        : (time > suite.latestEndMs! ? time : suite.latestEndMs);
    final duration = time - started.startMs;
    final validDuration = duration >= 0 ? duration : null;
    if (validDuration == null) {
      reasons.add('negative_duration');
      incompletePairs++;
    }
    final hidden = event['hidden'] == true;
    final wasSkipped = event['skipped'] == true;
    final result = event['result'];
    final resultText = result is String ? result : null;
    if (resultText == null) {
      reasons.add('missing_fields');
    }
    if (started.isLoading) {
      loadingEvents++;
      suite.loadingEvents++;
      if (validDuration != null) {
        suite.loadingMs += validDuration;
      }
      return;
    }
    if (hidden) {
      hiddenEvents++;
      suite.hidden++;
      return;
    }
    if (wasSkipped) {
      skipped++;
      suite.skipped++;
      suite.tests++;
    } else if (resultText == 'success') {
      passed++;
      suite.passed++;
      suite.tests++;
    } else {
      failed++;
      suite.failed++;
      suite.tests++;
    }
    if (validDuration != null) {
      suite.testTimeMs += validDuration;
    }
  }

  void _addDone(Map<String, Object?> event) {
    doneSeen = true;
    final success = event['success'];
    if (success is! bool) {
      reasons.add('missing_fields');
      return;
    }
    doneSuccess = success;
  }

  ReporterTiming build() {
    if (_lastLineMalformed) {
      reasons.add('truncated_event_tail');
    }
    if (_openTests.isNotEmpty) {
      incompletePairs += _openTests.length;
      reasons.add('unmatched_test_start');
    }
    if (!doneSeen && eventsTotal > 0) {
      reasons.add('missing_done_event');
    }
    if (eventsTotal == 0) {
      reasons.add('events_file_empty');
      return ReporterTiming.unavailable(
        reasons.contains('events_file_unreadable')
            ? 'events_file_unreadable'
            : 'events_file_empty',
      );
    }
    final files = <FileTiming>[];
    var testFileCount = 0;
    for (final suite in _suites.values) {
      if (suite.isAnchor) {
        continue;
      }
      final start = suite.earliestStartMs;
      final end = suite.latestEndMs;
      final span = start != null && end != null && end >= start
          ? end - start
          : null;
      if (span == null && suite.tests == 0 && suite.loadingEvents == 0) {
        continue;
      }
      if (suite.path != null) {
        testFileCount++;
      }
      files.add(
        FileTiming(
          path: suite.path,
          spanMs: span,
          testTimeMs: suite.testTimeMs,
          loadingMs: suite.loadingMs,
          tests: suite.tests,
          passed: suite.passed,
          failed: suite.failed,
          skipped: suite.skipped,
          hidden: suite.hidden,
          loading: suite.loadingEvents,
          incompletePairs: 0,
        ),
      );
    }
    files.sort((a, b) => (a.path ?? '').compareTo(b.path ?? ''));
    final uniqueReasons = <String>{...reasons}.toList(growable: false);
    final complete = uniqueReasons.isEmpty && doneSeen && incompletePairs == 0;
    return ReporterTiming(
      status: complete
          ? timingObservabilityComplete
          : timingObservabilityPartial,
      reasons: uniqueReasons,
      files: files,
      eventsTotal: eventsTotal,
      unknownEvents: unknownEvents,
      malformedLines: malformedLines,
      incompletePairs: incompletePairs,
      testFiles: testFileCount,
      passed: passed,
      failed: failed,
      skipped: skipped,
      hiddenEvents: hiddenEvents,
      loadingEvents: loadingEvents,
      firstEventMs: firstEventMs,
      lastEventMs: lastEventMs,
      executionStartMs: executionStartMs,
      executionEndMs: executionEndMs,
      doneSeen: doneSeen,
      doneSuccess: doneSuccess,
    );
  }
}

/// Counts the package imports in the generated coverage anchor test.
int? countAnchorLibraries(String repoRoot) {
  final file = File(p.join(repoRoot, coverageAnchorTestPath));
  if (!file.existsSync()) {
    return null;
  }
  try {
    final lines = file.readAsLinesSync();
    return lines.where((line) => line.startsWith("import 'package:")).length;
  } on FileSystemException {
    return null;
  }
}

Map<String, Object?>? _mapValue(Object? value) =>
    value is Map<String, Object?> ? value : null;

int? _intValue(Object? value) => value is num ? value.toInt() : null;

String _scalar(Object? value) => value == null ? 'unavailable' : '$value';

String _formatBool(Object? value) {
  if (value == true) return 'yes';
  if (value == false) return 'no';
  return 'unavailable';
}

String _formatBytes(int? bytes) {
  if (bytes == null) return 'unavailable';
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GiB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '$bytes bytes';
}

String _formatLimit(Map<String, Object?>? limit, String valueKey, String unit) {
  if (limit == null) return 'unavailable';
  final status = limit['status'];
  if (status == 'unlimited') return 'unlimited';
  if (status == 'limited') {
    final value = limit[valueKey];
    if (value is num) {
      if (unit == 'bytes') return _formatBytes(value.toInt());
      return '${value.toStringAsFixed(2)} $unit';
    }
  }
  final reason = limit['reason'];
  return reason is String && reason.isNotEmpty
      ? 'unavailable ($reason)'
      : 'unavailable';
}
