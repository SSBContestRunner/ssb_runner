import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ssb_ci/src/timing.dart';

const int timingTrendSchemaVersion = 1;
const int timingTrendWindowSize = 20;
const int timingTrendTargetP50Ms = 210000;
const int timingTrendTargetP95Ms = 270000;

/// Summaries loaded from a set of files or directories.
class TimingTrendInput {
  const new({required this.summaries, required this.issueCounts});

  final List<Map<String, Object?>> summaries;
  final Map<String, int> issueCounts;
}

/// Loads timing summary JSON files recursively from [paths].
///
/// Files that are not valid `test_timing_summary` JSON objects are skipped and
/// counted by reason rather than stored, so a stray file cannot pollute the
/// report or leak arbitrary content.
TimingTrendInput loadTimingTrendInput(List<String> paths) {
  final files = <String>{};
  for (final raw in paths) {
    final type = FileSystemEntity.typeSync(raw);
    if (type == FileSystemEntityType.file) {
      files.add(raw);
    } else if (type == FileSystemEntityType.directory) {
      final entities = Directory(raw).listSync(recursive: true);
      final found = <String>[
        for (final entity in entities)
          if (entity is File && entity.path.endsWith('.json')) entity.path,
      ]..sort();
      files.addAll(found);
    }
  }
  final sortedFiles = files.toList()..sort();
  final summaries = <Map<String, Object?>>[];
  final issues = <String, int>{};
  void recordIssue(String reason) {
    issues[reason] = (issues[reason] ?? 0) + 1;
  }

  for (final path in sortedFiles) {
    final Object? decoded;
    try {
      decoded = jsonDecode(File(path).readAsStringSync());
    } on Object {
      recordIssue('invalid_json');
      continue;
    }
    if (decoded is! Map<String, Object?>) {
      recordIssue('not_an_object');
      continue;
    }
    if (decoded['kind'] != testTimingKind) {
      recordIssue('unsupported_kind');
      continue;
    }
    final version = decoded['schema_version'];
    if (version is! num) {
      recordIssue('missing_schema_version');
      continue;
    }
    if (version.toInt() != testTimingSchemaVersion) {
      recordIssue('unsupported_schema_version');
      continue;
    }
    summaries.add(decoded);
  }
  return TimingTrendInput(summaries: summaries, issueCounts: issues);
}

/// Computes the read-only trend report from fixed or collected summaries.
Map<String, Object?> buildTimingTrendReport(
  List<Map<String, Object?>> summaries, {
  Map<String, int> inputIssues = const <String, int>{},
}) {
  final parsed = <_RunRecord>[];
  var missingFieldsCount = 0;
  for (final summary in summaries) {
    final record = _RunRecord.fromSummary(summary);
    if (record == null) {
      missingFieldsCount++;
      continue;
    }
    parsed.add(record);
  }

  // Deduplicate to the first attempt of each run id. Later attempts are
  // reported separately and can never replace an earlier failure.
  final byRun = <String, List<_RunRecord>>{};
  for (final record in parsed) {
    byRun.putIfAbsent(record.runId, () => <_RunRecord>[]).add(record);
  }
  final candidates = <_RunRecord>[];
  final reruns = <Map<String, Object?>>[];
  var duplicateAttempts = 0;
  var firstAttemptMissing = 0;
  final excludedTotals = <String, int>{};
  void countExcluded(String reason, [int count = 1]) {
    excludedTotals[reason] = (excludedTotals[reason] ?? 0) + count;
  }

  final runIds = byRun.keys.toList()..sort();
  for (final runId in runIds) {
    final records = List<_RunRecord>.of(byRun[runId]!)
      ..sort((a, b) {
        final byAttempt = a.attempt.compareTo(b.attempt);
        if (byAttempt != 0) return byAttempt;
        final byTime = a.timestamp.compareTo(b.timestamp);
        if (byTime != 0) return byTime;
        return a.fingerprint.compareTo(b.fingerprint);
      });
    final first = records.first;
    if (first.attempt != 1) {
      firstAttemptMissing++;
      countExcluded('first_attempt_missing');
      for (final record in records) {
        reruns.add(record.toRerunJson());
      }
      continue;
    }
    candidates.add(first);
    final seenAttempts = <int>{first.attempt};
    for (final record in records.skip(1)) {
      if (!seenAttempts.add(record.attempt)) {
        duplicateAttempts++;
        continue;
      }
      reruns.add(record.toRerunJson());
    }
  }
  if (missingFieldsCount > 0) {
    excludedTotals['missing_fields'] =
        (excludedTotals['missing_fields'] ?? 0) + missingFieldsCount;
  }

  final groups = <String, _GroupBuilder>{};
  for (final record in candidates) {
    final key = record.groupKey;
    final group = groups.putIfAbsent(key, () => _GroupBuilder(record));
    record.classify();
    if (record.exclusionReason != null) {
      group.countExcluded(record.exclusionReason!);
      countExcluded(record.exclusionReason!);
      continue;
    }
    group.eligible.add(record);
  }

  final groupReports = <Map<String, Object?>>[];
  final sortedGroups = groups.values.toList()
    ..sort((a, b) => a.sortKey.compareTo(b.sortKey));
  var totalSamples = 0;
  for (final group in sortedGroups) {
    group.eligible.sort((a, b) {
      final byTime = a.timestamp.compareTo(b.timestamp);
      if (byTime != 0) return byTime;
      return a.runId.compareTo(b.runId);
    });
    final eligibleCount = group.eligible.length;
    final selected = group.eligible.length > timingTrendWindowSize
        ? group.eligible.sublist(group.eligible.length - timingTrendWindowSize)
        : List<_RunRecord>.of(group.eligible);
    final olderCount = eligibleCount - selected.length;
    if (olderCount > 0) {
      group.countExcluded('older_than_window', olderCount);
      countExcluded('older_than_window', olderCount);
    }
    totalSamples += selected.length;
    groupReports.add(group.buildReport(selected, eligibleCount));
  }

  final totals = <String, Object?>{
    'summaries_loaded': summaries.length,
    'valid_summaries': parsed.length,
    'unique_runs': byRun.length,
    'reruns': reruns.length,
    'candidates': candidates.length,
    'samples': totalSamples,
    'excluded': excludedTotals,
    'input_issues': inputIssues,
    'duplicate_attempts_ignored': duplicateAttempts,
    'first_attempt_missing': firstAttemptMissing,
    'missing_fields': missingFieldsCount,
  };
  return <String, Object?>{
    'schema_version': timingTrendSchemaVersion,
    'window_size': timingTrendWindowSize,
    'targets': const <String, Object?>{
      'p50_ms': timingTrendTargetP50Ms,
      'p95_ms': timingTrendTargetP95Ms,
    },
    'totals': totals,
    'reruns': reruns,
    'groups': groupReports,
  };
}

/// Renders the human-readable trend report.
String renderTimingTrendMarkdown(Map<String, Object?> report) {
  final buffer = StringBuffer()
    ..writeln('### Test timing trend')
    ..writeln();
  final totals = _map(report['totals']);
  if (totals != null) {
    final excluded = _map(totals['excluded']);
    final excludedText = excluded == null || excluded.isEmpty
        ? 'none'
        : excluded.entries
              .map((entry) => '${entry.key}=${entry.value}')
              .join(', ');
    final issues = _map(totals['input_issues']);
    final issuesText = issues == null || issues.isEmpty
        ? 'none'
        : issues.entries
              .map((entry) => '${entry.key}=${entry.value}')
              .join(', ');
    buffer
      ..writeln(
        '- Summaries loaded: ${totals['summaries_loaded']}; '
        'unique runs: ${totals['unique_runs']}; '
        'samples: ${totals['samples']}; reruns: ${totals['reruns']}',
      )
      ..writeln('- Excluded: $excludedText')
      ..writeln('- Input issues: $issuesText');
  }
  final reruns = report['reruns'];
  if (reruns is List && reruns.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('Reruns (separate from samples):');
    for (final raw in reruns) {
      final rerun = _map(raw);
      if (rerun == null) continue;
      buffer.writeln(
        '- run `${rerun['run_id']}` attempt ${rerun['attempt']}: '
        'exit ${rerun['exit_code']}, duration '
        '${_formatDuration(_int(rerun['duration_ms']))}, '
        'observability ${rerun['observability_status']}',
      );
    }
  }
  final groups = report['groups'];
  if (groups is! List || groups.isEmpty) {
    buffer
      ..writeln()
      ..writeln('No comparable timing samples.');
    return buffer.toString();
  }
  for (final raw in groups) {
    final group = _map(raw);
    if (group == null) continue;
    final key = _map(group['group']) ?? const <String, Object?>{};
    final label = key.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join(', ');
    buffer
      ..writeln()
      ..writeln(
        '#### ${group['baseline'] == true ? 'Baseline' : 'Comparison'}: $label',
      )
      ..writeln(
        '- Samples: ${group['sample_count']}/${group['eligible_count']} eligible '
        '(required ${group['required_samples']})',
      )
      ..writeln(
        '- P50: ${_formatDuration(_int(group['p50_ms']))}, '
        'P95: ${_formatDuration(_int(group['p95_ms']))}, '
        'max: ${_formatDuration(_int(group['max_ms']))}',
      )
      ..writeln(
        '- Over budget: ${group['over_budget_count']} of '
        '${group['sample_count']}',
      );
    final meets = group['meets_targets'];
    final targetText = meets == null
        ? 'not evaluated (insufficient samples)'
        : (meets == true ? 'met' : 'not met');
    buffer.writeln(
      '- Targets (P50 <= ${_formatDuration(timingTrendTargetP50Ms)}, '
      'P95 <= ${_formatDuration(timingTrendTargetP95Ms)}): $targetText',
    );
    final excluded = _map(group['excluded']);
    if (excluded != null && excluded.isNotEmpty) {
      buffer.writeln(
        '- Excluded in group: '
        '${excluded.entries.map((entry) => '${entry.key}=${entry.value}').join(', ')}',
      );
    }
    final annotations = group['annotations'];
    if (annotations is List && annotations.isNotEmpty) {
      buffer.writeln('- Annotations:');
      for (final rawAnnotation in annotations) {
        final annotation = _map(rawAnnotation);
        if (annotation == null) continue;
        buffer.writeln(
          '  - ${annotation['run_id']}: ${annotation['change']} '
          '${annotation['from']} -> ${annotation['to']}',
        );
      }
    }
  }
  return buffer.toString();
}

class _RunRecord {
  new({
    required this.runId,
    required this.attempt,
    required this.timestamp,
    required this.event,
    required this.ref,
    required this.arch,
    required this.cpuModel,
    required this.nproc,
    required this.memoryTotalBytes,
    required this.container,
    required this.flutterVersion,
    required this.concurrency,
    required this.coverageParameters,
    required this.schemaVersion,
    required this.durationMs,
    required this.budgetSeconds,
    required this.exitCode,
    required this.observabilityStatus,
    required this.observabilityComplete,
    required this.nativeRebuild,
    required this.testFiles,
    required this.anchorLibraries,
    required this.depsCacheHit,
    required this.nativeCacheHit,
    required this.randomSeed,
    required this.fingerprint,
  });

  static _RunRecord? fromSummary(Map<String, Object?> summary) {
    final identity = _map(summary['identity']);
    final resources = _map(summary['resources']);
    final result = _map(summary['result']);
    final caches = _map(summary['caches']);
    final observability = _map(summary['observability']);
    final suite = _map(summary['suite']);
    if (identity == null || resources == null || result == null) {
      return null;
    }
    final runId = _string(identity['run_id']);
    final generatedAt = _string(summary['generated_at']);
    final durationMs = _int(result['duration_ms']);
    final budgetSeconds = _int(result['budget_seconds']);
    final exitCode = _int(result['exit_code']);
    if (runId == null || generatedAt == null) {
      return null;
    }
    final timestamp = DateTime.tryParse(generatedAt);
    if (timestamp == null || budgetSeconds == null || exitCode == null) {
      return null;
    }
    final toolchain = _map(identity['toolchain']);
    final attempt = int.tryParse(_string(identity['run_attempt']) ?? '') ?? 1;
    final flutterVersion = _string(toolchain?['flutter']);
    final coverage = summary['coverage_parameters'];
    final coverageParameters = <String>[
      if (coverage is List)
        for (final entry in coverage)
          if (entry is String) entry,
    ];
    final event = _string(identity['event']) ?? 'unknown';
    final ref = _string(identity['ref']);
    final arch = _string(resources['architecture']);
    final cpuModel = _string(resources['cpu_model']);
    final nproc = _int(resources['nproc']);
    final memory = _int(resources['memory_total_bytes']);
    final containerImage = _string(identity['container_image']);
    final containerDigest = _string(identity['container_digest']);
    final containerCpu = _map(resources['container_cpu']);
    final containerMemory = _map(resources['container_memory']);
    final container = <String>[
      ?containerImage,
      ?containerDigest,
      if (containerCpu != null)
        'cpu:${containerCpu['status']}:${containerCpu['quota_cores']}',
      if (containerMemory != null)
        'mem:${containerMemory['status']}:${containerMemory['limit_bytes']}',
    ].join('|');
    final concurrency = _int(resources['concurrency']);
    final schemaVersion = _int(summary['schema_version']) ?? 0;
    final obsStatus = _string(observability?['status']) ?? 'unknown';
    final obsComplete = observability?['complete'] == true;
    final suiteFiles = _int(result['test_files']) ?? _int(suite?['test_files']);
    final anchorLibraries = _int(result['anchor_libraries']);
    final nativeRebuild = caches?['native_rebuild_detected'] == true;
    final fingerprint = jsonEncode(summary);
    return _RunRecord(
      runId: runId,
      attempt: attempt,
      timestamp: timestamp.toUtc(),
      event: event,
      ref: ref,
      arch: arch,
      cpuModel: cpuModel,
      nproc: nproc,
      memoryTotalBytes: memory,
      container: container,
      flutterVersion: flutterVersion,
      concurrency: concurrency,
      coverageParameters: coverageParameters,
      schemaVersion: schemaVersion,
      durationMs: durationMs,
      budgetSeconds: budgetSeconds,
      exitCode: exitCode,
      observabilityStatus: obsStatus,
      observabilityComplete: obsComplete,
      nativeRebuild: nativeRebuild,
      testFiles: suiteFiles,
      anchorLibraries: anchorLibraries,
      depsCacheHit: _boolOrNull(caches?['deps_cache_hit']),
      nativeCacheHit: _boolOrNull(caches?['native_cache_hit']),
      randomSeed: result['random_seed'] == null
          ? null
          : '${result['random_seed']}',
      fingerprint: fingerprint,
    );
  }

  final String runId;
  final int attempt;
  final DateTime timestamp;
  final String event;
  final String? ref;
  final String? arch;
  final String? cpuModel;
  final int? nproc;
  final int? memoryTotalBytes;
  final String container;
  final String? flutterVersion;
  final int? concurrency;
  final List<String> coverageParameters;
  final int schemaVersion;
  final int? durationMs;
  final int? budgetSeconds;
  final int exitCode;
  final String observabilityStatus;
  final bool observabilityComplete;
  final bool nativeRebuild;
  final int? testFiles;
  final int? anchorLibraries;
  final bool? depsCacheHit;
  final bool? nativeCacheHit;
  final String? randomSeed;
  final String fingerprint;

  String? exclusionReason;

  Map<String, Object?> get groupMap => <String, Object?>{
    'event': event,
    'ref': ref,
    'platform_arch': arch,
    'runner_spec': 'nproc=$nproc;memory=$memoryTotalBytes',
    'container': container.isEmpty ? null : container,
    'flutter_version': flutterVersion,
    'concurrency': concurrency,
    'coverage_parameters': coverageParameters.join(' '),
    'schema_version': schemaVersion,
  };

  String get groupKey {
    final entries = groupMap.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return jsonEncode(<String, Object?>{
      for (final entry in entries) entry.key: entry.value,
    });
  }

  bool get baseline => event == 'push' && (ref == null || ref == 'main');

  String get sortKey =>
      '$event|${ref ?? ''}|${arch ?? ''}|$container'
      '|${flutterVersion ?? ''}|$concurrency|${coverageParameters.join(' ')}'
      '|$schemaVersion|$nproc|$memoryTotalBytes';

  void classify() {
    if (exitCode == 130 || exitCode == 143) {
      exclusionReason = 'cancelled';
      return;
    }
    if (exitCode != 0) {
      exclusionReason = 'test_failed';
      return;
    }
    if (nativeRebuild) {
      exclusionReason = 'native_rebuild';
      return;
    }
    if (!observabilityComplete) {
      exclusionReason = observabilityStatus == timingObservabilityUnavailable
          ? 'missing_observation'
          : 'incomplete_observation';
      return;
    }
    if (durationMs == null) {
      exclusionReason = 'missing_fields';
      return;
    }
    exclusionReason = null;
  }

  Map<String, Object?> toSampleJson() => <String, Object?>{
    'run_id': runId,
    'generated_at': timestamp.toIso8601String(),
    'duration_ms': durationMs,
    'budget_ms': budgetSeconds == null ? null : budgetSeconds! * 1000,
    'over_budget':
        durationMs != null &&
        budgetSeconds != null &&
        durationMs! > budgetSeconds! * 1000,
    'random_seed': randomSeed,
    'test_files': testFiles,
    'anchor_libraries': anchorLibraries,
    'deps_cache_hit': depsCacheHit,
    'native_cache_hit': nativeCacheHit,
    'cpu_model': cpuModel,
  };

  Map<String, Object?> toRerunJson() => <String, Object?>{
    'run_id': runId,
    'attempt': attempt,
    'duration_ms': durationMs,
    'exit_code': exitCode,
    'observability_status': observabilityStatus,
    'native_rebuild_detected': nativeRebuild,
  };
}

class _GroupBuilder {
  new(_RunRecord sample)
    : groupMap = sample.groupMap,
      baseline = sample.baseline,
      sortKey = sample.sortKey;

  final Map<String, Object?> groupMap;
  final bool baseline;
  final String sortKey;
  final List<_RunRecord> eligible = <_RunRecord>[];
  final Map<String, int> excluded = <String, int>{};

  void countExcluded(String reason, [int count = 1]) {
    excluded[reason] = (excluded[reason] ?? 0) + count;
  }

  Map<String, Object?> buildReport(
    List<_RunRecord> selected,
    int eligibleCount,
  ) {
    final durations = <int>[
      for (final record in selected)
        if (record.durationMs != null) record.durationMs!,
    ]..sort();
    final p50 = _nearestRank(durations, 0.5);
    final p95 = _nearestRank(durations, 0.95);
    final maxMs = durations.isEmpty ? null : durations.last;
    final minMs = durations.isEmpty ? null : durations.first;
    final overBudget = selected.where((record) {
      final budget = record.budgetSeconds;
      final duration = record.durationMs;
      return budget != null && duration != null && duration > budget * 1000;
    }).length;
    final enough = selected.length >= timingTrendWindowSize;
    final meets = enough
        ? p50 != null &&
              p95 != null &&
              p50 <= timingTrendTargetP50Ms &&
              p95 <= timingTrendTargetP95Ms
        : null;
    return <String, Object?>{
      'group': groupMap,
      'baseline': baseline,
      'eligible_count': eligibleCount,
      'sample_count': selected.length,
      'required_samples': timingTrendWindowSize,
      'p50_ms': p50,
      'p95_ms': p95,
      'min_ms': minMs,
      'max_ms': maxMs,
      'over_budget_count': overBudget,
      'meets_targets': meets,
      'samples': [for (final record in selected) record.toSampleJson()],
      'excluded': excluded,
      'annotations': _annotations(selected),
    };
  }

  List<Map<String, Object?>> _annotations(List<_RunRecord> samples) {
    final annotations = <Map<String, Object?>>[];
    for (var index = 1; index < samples.length; index++) {
      final previous = samples[index - 1];
      final current = samples[index];
      void compare(String change, Object? before, Object? after) {
        if (before != after) {
          annotations.add(<String, Object?>{
            'run_id': current.runId,
            'change': change,
            'from': before,
            'to': after,
          });
        }
      }

      compare('cpu_model', previous.cpuModel, current.cpuModel);
      compare('deps_cache_hit', previous.depsCacheHit, current.depsCacheHit);
      compare(
        'native_cache_hit',
        previous.nativeCacheHit,
        current.nativeCacheHit,
      );
      compare('suite_size', previous.testFiles, current.testFiles);
      compare(
        'anchor_libraries',
        previous.anchorLibraries,
        current.anchorLibraries,
      );
    }
    return annotations;
  }
}

int? _nearestRank(List<int> sortedAscending, double percentile) {
  if (sortedAscending.isEmpty) {
    return null;
  }
  final rank = (percentile * sortedAscending.length).ceil();
  final index = math.max(0, math.min(sortedAscending.length - 1, rank - 1));
  return sortedAscending[index];
}

Map<String, Object?>? _map(Object? value) =>
    value is Map<String, Object?> ? value : null;

int? _int(Object? value) => value is num ? value.toInt() : null;

String? _string(Object? value) {
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return null;
}

bool? _boolOrNull(Object? value) => value is bool ? value : null;

String _formatDuration(int? milliseconds) {
  if (milliseconds == null) {
    return 'unavailable';
  }
  return '${(milliseconds / 1000).toStringAsFixed(2)} s';
}
