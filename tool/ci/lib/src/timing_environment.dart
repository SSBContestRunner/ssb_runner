import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/timing.dart';

typedef TimingTextReader = String? Function(String path);
typedef TimingCommandProbe = String? Function(
  String executable,
  List<String> arguments,
);

/// Injectable host and process probes so timing environment collection is
/// deterministic in unit tests.
class TimingHostProbe {
  const new({
    this.readText = _defaultReadText,
    this.runCommand = _defaultRunCommand,
    this.processorCount = _defaultProcessorCount,
    this.dartVersion = _defaultDartVersion,
  });

  final TimingTextReader readText;
  final TimingCommandProbe runCommand;
  final int Function() processorCount;
  final String Function() dartVersion;
}

String? _defaultReadText(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) {
      return null;
    }
    return file.readAsStringSync();
  } on Object {
    return null;
  }
}

String? _defaultRunCommand(String executable, List<String> arguments) {
  try {
    final result = Process.runSync(executable, arguments);
    if (result.exitCode != 0) {
      return null;
    }
    final output = result.stdout;
    return output is String ? output.trim() : null;
  } on Object {
    return null;
  }
}

int _defaultProcessorCount() => Platform.numberOfProcessors;

String _defaultDartVersion() => Platform.version.split(' ').first;

/// Environment identity and resource snapshot for one full-suite run.
class TimingEnvironmentSnapshot {
  const new({required this.identity, required this.resources});

  final Map<String, Object?> identity;
  final Map<String, Object?> resources;
}

/// Collects the run identity and resource facts defined by the timing design.
///
/// Every unavailable value is recorded as `null`; container limits distinguish
/// `unlimited` from an unreadable or missing cgroup file (`unavailable`).
TimingEnvironmentSnapshot collectTimingEnvironment({
  required String repoRoot,
  required Map<String, String> environment,
  required int? concurrency,
  TimingHostProbe probe = const TimingHostProbe(),
}) {
  final flutterVersion = _flutterVersionFromFvmrc(repoRoot, probe.readText);
  final identity = <String, Object?>{
    'repository': _envValue(environment, 'GITHUB_REPOSITORY'),
    'event': _envValue(environment, 'GITHUB_EVENT_NAME'),
    'ref': _envValue(environment, 'GITHUB_REF_NAME'),
    'commit_sha': _envValue(environment, 'GITHUB_SHA'),
    'run_id': _envValue(environment, 'GITHUB_RUN_ID'),
    'run_attempt': _envValue(environment, 'GITHUB_RUN_ATTEMPT'),
    'job': _envValue(environment, 'GITHUB_JOB'),
    'toolchain': <String, Object?>{
      'flutter': flutterVersion,
      'dart': probe.dartVersion(),
    },
    'container_image':
        _envValue(environment, 'TEST_TIMING_CONTAINER_IMAGE') ??
        _envValue(environment, 'CONTAINER_IMAGE'),
    'container_digest':
        _envValue(environment, 'TEST_TIMING_CONTAINER_DIGEST') ??
        _envValue(environment, 'CONTAINER_DIGEST'),
  };
  final resources = <String, Object?>{
    'architecture':
        _envValue(environment, 'RUNNER_ARCH') ??
        _nonEmpty(probe.runCommand('uname', const <String>['-m'])),
    'cpu_model': _cpuModel(probe),
    'nproc': _processorCount(probe),
    'concurrency': concurrency ?? probe.processorCount(),
    'memory_total_bytes': _totalMemoryBytes(probe),
    'container_cpu': _containerCpuLimit(probe.readText),
    'container_memory': _containerMemoryLimit(probe.readText),
  };
  return TimingEnvironmentSnapshot(identity: identity, resources: resources);
}

/// Builds the cache and native-hook observation section.
Map<String, Object?> buildTimingCaches({
  required String repoRoot,
  required Map<String, String> environment,
  required bool nativeRebuildDetected,
  required List<String> changedNativeRecords,
  required List<String> staleInputs,
}) => <String, Object?>{
  'deps_cache_hit': _cacheHit(environment, 'DEPS_CACHE_HIT'),
  'native_cache_hit': _cacheHit(environment, 'NATIVE_CACHE_HIT'),
  'native_rebuild_detected': nativeRebuildDetected,
  'changed_native_records': sanitizeTimingPaths(repoRoot, changedNativeRecords),
  'stale_inputs': sanitizeTimingPaths(repoRoot, staleInputs),
};

/// Keeps only repository-relative paths and `env:<name>` markers.
List<String> sanitizeTimingPaths(String repoRoot, List<String> values) {
  final result = <String>{};
  for (final raw in values) {
    if (raw.startsWith('env:')) {
      final name = raw.substring('env:'.length);
      if (name.isNotEmpty) {
        result.add('env:$name');
      }
      continue;
    }
    final relative = repoRelativePath(repoRoot, raw);
    if (relative != null && relative.isNotEmpty) {
      result.add(relative);
    }
  }
  final list = result.toList()..sort();
  return list;
}

String? _envValue(Map<String, String> environment, String key) {
  final value = environment[key];
  if (value == null || value.trim().isEmpty) {
    return null;
  }
  return value.trim();
}

String? _nonEmpty(String? value) {
  if (value == null || value.trim().isEmpty) {
    return null;
  }
  return value.trim();
}

bool? _cacheHit(Map<String, String> environment, String key) {
  if (!environment.containsKey(key)) {
    return null;
  }
  final raw = environment[key]?.trim().toLowerCase();
  if (raw == 'true') return true;
  if (raw == 'false' || raw == null || raw.isEmpty) return false;
  return null;
}

String? _flutterVersionFromFvmrc(String repoRoot, TimingTextReader readText) {
  final content = readText(p.join(repoRoot, '.fvmrc'));
  if (content == null) {
    return null;
  }
  try {
    final decoded = jsonDecode(content);
    if (decoded is Map<String, Object?>) {
      final flutter = decoded['flutter'];
      return flutter is String && flutter.trim().isNotEmpty
          ? flutter.trim()
          : null;
    }
  } on FormatException {
    return null;
  }
  return null;
}

String? _cpuModel(TimingHostProbe probe) {
  final cpuInfo = probe.readText('/proc/cpuinfo');
  if (cpuInfo != null) {
    final match = RegExp(
      r'^model name\s*:\s*(.+)$',
      multiLine: true,
    ).firstMatch(cpuInfo);
    if (match != null) {
      return match.group(1)?.trim();
    }
  }
  final sysctl = _nonEmpty(
    probe.runCommand('sysctl', const <String>[
      '-n',
      'machdep.cpu.brand_string',
    ]),
  );
  if (sysctl != null) {
    return sysctl;
  }
  return _nonEmpty(
    probe.runCommand('sysctl', const <String>['-n', 'hw.model']),
  );
}

int? _processorCount(TimingHostProbe probe) {
  final command = probe.runCommand('nproc', const <String>[]);
  if (command != null) {
    final parsed = int.tryParse(command.trim());
    if (parsed != null && parsed > 0) {
      return parsed;
    }
  }
  final fallback = probe.processorCount();
  return fallback > 0 ? fallback : null;
}

int? _totalMemoryBytes(TimingHostProbe probe) {
  final meminfo = probe.readText('/proc/meminfo');
  if (meminfo != null) {
    final match = RegExp(
      r'^MemTotal:\s*(\d+)\s*kB',
      multiLine: true,
    ).firstMatch(meminfo);
    if (match != null) {
      final kb = int.tryParse(match.group(1) ?? '');
      if (kb != null && kb > 0) {
        return kb * 1024;
      }
    }
  }
  final sysctl = probe.runCommand('sysctl', const <String>['-n', 'hw.memsize']);
  if (sysctl != null) {
    final parsed = int.tryParse(sysctl.trim());
    if (parsed != null && parsed > 0) {
      return parsed;
    }
  }
  return null;
}

Map<String, Object?> _containerCpuLimit(TimingTextReader readText) {
  final v2 = readText('/sys/fs/cgroup/cpu.max');
  if (v2 != null) {
    final parts = v2.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts[0] == 'max') {
      return _unlimitedLimit('quota_cores');
    }
    if (parts.length >= 2) {
      final quota = int.tryParse(parts[0]);
      final period = int.tryParse(parts[1]);
      if (quota != null && quota > 0 && period != null && period > 0) {
        return <String, Object?>{
          'status': 'limited',
          'quota_cores': quota / period,
        };
      }
    }
    return _unavailableLimit('quota_cores', 'malformed_cgroup_v2_cpu_max');
  }
  final quotaText = readText('/sys/fs/cgroup/cpu/cpu.cfs_quota_us');
  final periodText = readText('/sys/fs/cgroup/cpu/cpu.cfs_period_us');
  if (quotaText == null && periodText == null) {
    return _unavailableLimit('quota_cores', 'cgroup_cpu_limit_not_found');
  }
  if (quotaText != null && quotaText.trim() == '-1') {
    return _unlimitedLimit('quota_cores');
  }
  final quota = int.tryParse(quotaText?.trim() ?? '');
  final period = int.tryParse(periodText?.trim() ?? '');
  if (quota != null && quota > 0 && period != null && period > 0) {
    return <String, Object?>{
      'status': 'limited',
      'quota_cores': quota / period,
    };
  }
  return _unavailableLimit('quota_cores', 'malformed_cgroup_v1_cpu');
}

Map<String, Object?> _containerMemoryLimit(TimingTextReader readText) {
  final v2 = readText('/sys/fs/cgroup/memory.max');
  if (v2 != null) {
    final value = v2.trim();
    if (value == 'max') {
      return _unlimitedLimit('limit_bytes');
    }
    final bytes = int.tryParse(value);
    if (bytes != null && bytes > 0) {
      return _limitedLimit('limit_bytes', bytes);
    }
    return _unavailableLimit('limit_bytes', 'malformed_cgroup_v2_memory_max');
  }
  final v1 = readText('/sys/fs/cgroup/memory/memory.limit_in_bytes');
  if (v1 == null) {
    return _unavailableLimit('limit_bytes', 'cgroup_memory_limit_not_found');
  }
  final bytes = int.tryParse(v1.trim());
  if (bytes == null || bytes <= 0) {
    return _unavailableLimit('limit_bytes', 'malformed_cgroup_v1_memory_limit');
  }
  // cgroup v1 reports "no limit" as a very large page-aligned number.
  if (bytes >= 1 << 60) {
    return _unlimitedLimit('limit_bytes');
  }
  return _limitedLimit('limit_bytes', bytes);
}

Map<String, Object?> _unlimitedLimit(String valueKey) => <String, Object?>{
  'status': 'unlimited',
  valueKey: null,
};

Map<String, Object?> _limitedLimit(String valueKey, num value) =>
    <String, Object?>{'status': 'limited', valueKey: value};

Map<String, Object?> _unavailableLimit(String valueKey, String reason) =>
    <String, Object?>{
      'status': 'unavailable',
      valueKey: null,
      'reason': reason,
    };
