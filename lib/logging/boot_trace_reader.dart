import 'dart:io';

import 'package:ssb_runner/logging/app_logger.dart';

/// Native startup timeline written by `windows/runner/startup_trace.cpp`.
///
/// All durations are relative to `entry` and come from the native performance
/// counter, so they are immune to system clock changes. Missing or partially
/// written files yield null or absent fields instead of an exception.
class NativeBootTrace {
  const new({required this.native, required this.stall});

  final ({
    String? state,
    int? entryUtcMs,
    int? elapsedUs,
    Map<String, int> phasesUs,
    String? lastPhase,
  })
  native;
  final ({
    bool timedOut,
    bool dartStalled,
    String? dartPhase,
    int? dartStep,
    int? dartGapMs,
  })
  stall;

  /// Last `state` seen: `entry`, `timeout`, `shown` or `dart_stalled`.
  String? get state => native.state;

  /// Wall clock time of the first instruction in the runner.
  int? get entryUtcMs => native.entryUtcMs;

  /// Duration of the last record, relative to `entry`.
  int? get elapsedUs => native.elapsedUs;

  /// Completed native phases in microseconds.
  Map<String, int> get phasesUs => native.phasesUs;

  /// Last native phase reached.
  String? get lastPhase => native.lastPhase;

  /// True when any record carries `state=timeout`.
  bool get timedOut => stall.timedOut;

  /// True when any record carries `state=dart_stalled`.
  bool get dartStalled => stall.dartStalled;

  /// Last heartbeat phase reported before the stall.
  String? get dartPhase => stall.dartPhase;

  /// Last BOOT step index reported before the stall.
  int? get dartStep => stall.dartStep;

  /// Milliseconds between the last heartbeat and the stall record.
  int? get dartGapMs => stall.dartGapMs;
}

const Map<String, String> _phaseKeys = <String, String>{
  'window_us': 'window',
  'controller_us': 'controller',
  'plugins_us': 'plugins',
  'first_frame_us': 'first_frame',
};

/// Path of the trace file owned by the current process.
String bootTraceFilePath(String directory) {
  final separator = directory.endsWith(Platform.pathSeparator)
      ? ''
      : Platform.pathSeparator;
  return '$directory${separator}boot_$pid.log';
}

/// Reads and merges the native timeline of the current process.
///
/// Returns null when the file is absent, unreadable or empty.
Future<NativeBootTrace?> readBootTrace(String directory) async {
  final file = File(bootTraceFilePath(directory));
  List<String> lines;
  try {
    if (!file.existsSync()) {
      return null;
    }
    lines = await file.readAsLines();
  } on FileSystemException {
    return null;
  }
  if (lines.isEmpty) {
    return null;
  }

  final builder = _BootTraceBuilder();
  lines.forEach(builder.add);
  return builder.build();
}

class _BootTraceBuilder {
  String? _state;
  int? _entryUtcMs;
  int? _elapsedUs;
  String? _lastPhase;
  String? _dartPhase;
  int? _dartStep;
  int? _dartGapMs;
  var _timedOut = false;
  var _dartStalled = false;
  var _recognised = false;
  final Map<String, int> _phasesUs = <String, int>{};

  void add(String line) {
    final values = _parseLine(line);
    if (values.isEmpty) {
      return;
    }
    _recognised = true;
    _readState(values);
    _readScalars(values);
    _readPhases(values);
  }

  NativeBootTrace? build() {
    if (!_recognised) {
      return null;
    }
    return NativeBootTrace(
      native: (
        state: _state,
        entryUtcMs: _entryUtcMs,
        elapsedUs: _elapsedUs,
        phasesUs: _phasesUs,
        lastPhase: _lastPhase,
      ),
      stall: (
        timedOut: _timedOut,
        dartStalled: _dartStalled,
        dartPhase: _dartPhase,
        dartStep: _dartStep,
        dartGapMs: _dartGapMs,
      ),
    );
  }

  void _readState(Map<String, String> values) {
    final lineState = values['state'];
    _timedOut = _timedOut || lineState == 'timeout';
    _dartStalled = _dartStalled || lineState == 'dart_stalled';
    _state = lineState ?? _state;
  }

  void _readScalars(Map<String, String> values) {
    _entryUtcMs = _toInt(values['entry_utc_ms']) ?? _entryUtcMs;
    _elapsedUs = _toInt(values['elapsed_us']) ?? _elapsedUs;
    _lastPhase = values['phase'] ?? _lastPhase;
    _dartPhase = values['dart_phase'] ?? _dartPhase;
    _dartStep = _toInt(values['dart_step']) ?? _dartStep;
    _dartGapMs = _toInt(values['dart_gap_ms']) ?? _dartGapMs;
  }

  void _readPhases(Map<String, String> values) {
    for (final entry in _phaseKeys.entries) {
      final value = _toInt(values[entry.key]);
      if (value == null) {
        continue;
      }
      final previous = _phasesUs[entry.value];
      if (previous == null || value > previous) {
        _phasesUs[entry.value] = value;
      }
    }
  }
}

/// Deletes the trace file of the current process. Best effort.
Future<void> deleteBootTrace(String directory) async {
  try {
    final file = File(bootTraceFilePath(directory));
    if (file.existsSync()) {
      await file.delete();
    }
  } on FileSystemException catch (error) {
    log.debug(
      'boot trace cleanup failed',
      tag: 'boot',
      fields: <String, Object?>{'error': '$error'},
    );
  }
}

Map<String, String> _parseLine(String line) {
  final values = <String, String>{};
  for (final token in line.split(' ')) {
    final separator = token.indexOf('=');
    if (separator <= 0 || separator == token.length - 1) {
      continue;
    }
    values[token.substring(0, separator)] = token.substring(separator + 1);
  }
  return values;
}

int? _toInt(String? value) => value == null ? null : int.tryParse(value);
