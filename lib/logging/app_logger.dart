import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

import 'package:ssb_runner/logging/app_log_printer.dart';
import 'package:ssb_runner/logging/redaction.dart';

part 'app_logger_globals.dart';

const int _contextBufferSize = 200;
const int _preFrameBufferSize = 512;

/// Lines kept for the web diagnostic buffer. The export and "copy diagnostics"
/// read this instead of a file, so it is larger than the crash context ring.
const int _diagnosticBufferSize = 5000;
const int _maxLogFileSizeKb = 5 * 1024;
const int _maxRotatedFileCount = 10;

const Level _defaultLevel = kReleaseMode ? Level.info : Level.debug;

/// Application logging facade.
///
/// Wraps `package:logger` with tag/field support, path redaction and a
/// context dump that is written into the log file whenever an error is
/// recorded.
class AppLogger {
  /// Logger backed by an in-memory ring buffer only.
  ///
  /// Used on the web, where there is no writable filesystem. The buffer is what
  /// "copy diagnostics" and the log export read, so it keeps more lines than
  /// the crash context ring. [pending] replays the pre-frame records.
  factory memoryBacked({List<OutputEvent> pending = const <OutputEvent>[]}) {
    final primaryFilter = ProductionFilter()..level = _defaultLevel;
    final ring = MemoryOutput(bufferSize: _diagnosticBufferSize);
    pending.forEach(ring.output);

    final primary = Logger(
      filter: primaryFilter,
      output: ring,
      printer: AppLogPrinter(),
    );

    final filters = <LogFilter>[primaryFilter];
    Logger? console;
    if (!kReleaseMode) {
      final consoleFilter = ProductionFilter()..level = _defaultLevel;
      filters.add(consoleFilter);
      console = Logger(
        filter: consoleFilter,
        output: ConsoleOutput(),
        printer: AppLogPrinter(),
      );
    }

    return AppLogger._((
      primary: primary,
      console: console,
      filters: filters,
      ring: ring,
      file: null,
    ));
  }

  new _(
    ({
      Logger primary,
      Logger? console,
      List<LogFilter> filters,
      MemoryOutput? ring,
      AdvancedFileOutput? file,
    })
    parts,
  ) : _primary = parts.primary,
      _console = parts.console,
      _filters = parts.filters,
      _ring = parts.ring,
      _file = parts.file;

  /// Console-only logger used before the file sink is available.
  factory consoleOnly() {
    final filter = ProductionFilter()..level = _defaultLevel;
    final logger = Logger(
      filter: filter,
      output: ConsoleOutput(),
      printer: AppLogPrinter(),
    );

    return AppLogger._((
      primary: logger,
      console: null,
      filters: <LogFilter>[filter],
      ring: null,
      file: null,
    ));
  }

  /// Logger backed by a rotating file sink and an in-memory context buffer.
  factory fileBacked({required String directory, required String header}) {
    final primaryFilter = ProductionFilter()..level = _defaultLevel;
    final ring = MemoryOutput(bufferSize: _contextBufferSize);
    // Flush lifecycle milestones (`BOOT`, `Training started`, `Answer served`,
    // `QSO logged`, `exit requested`) immediately so a subsequent main-thread
    // stall never drops them in the 2-second buffer; keep DEBUG/TRACE buffered.
    final file = AdvancedFileOutput(
      path: directory,
      maxFileSizeKB: _maxLogFileSizeKb,
      maxRotatedFilesCount: _maxRotatedFileCount,
      fileHeader: header,
      writeImmediately: const <Level>[
        Level.info,
        Level.warning,
        Level.error,
        Level.fatal,
      ],
    );

    final primary = Logger(
      filter: primaryFilter,
      output: MultiOutput(<LogOutput>[file, ring]),
      printer: AppLogPrinter(),
    );

    final filters = <LogFilter>[primaryFilter];
    Logger? console;
    if (!kReleaseMode) {
      final consoleFilter = ProductionFilter()..level = _defaultLevel;
      filters.add(consoleFilter);
      console = Logger(
        filter: consoleFilter,
        output: ConsoleOutput(),
        printer: AppLogPrinter(),
      );
    }

    return AppLogger._((
      primary: primary,
      console: console,
      filters: filters,
      ring: ring,
      file: file,
    ));
  }

  /// Logger used before the first frame: keeps records in memory only.
  ///
  /// No file is opened and no directory is resolved, so installing it does not
  /// put any IO on the first-frame path. [restoreFileBacked] replays the
  /// buffer once the file sink is ready.
  factory buffered({int bufferSize = _preFrameBufferSize}) {
    final filter = ProductionFilter()..level = _defaultLevel;
    final ring = MemoryOutput(bufferSize: bufferSize);
    final logger = Logger(
      filter: filter,
      output: MultiOutput(<LogOutput>[
        ring,
        if (!kReleaseMode) ConsoleOutput(),
      ]),
      printer: AppLogPrinter(),
    );

    return AppLogger._((
      primary: logger,
      console: null,
      filters: <LogFilter>[filter],
      ring: ring,
      file: null,
    ));
  }

  /// Creates the file-backed logger and writes everything the pre-frame
  /// buffer captured into it, keeping the original timestamps.
  ///
  /// The session header is written by `AdvancedFileOutput.init`, which is why
  /// the sink is awaited before the replay starts.
  static Future<AppLogger> restoreFileBacked({
    required String directory,
    required String header,
    required List<OutputEvent> pending,
  }) async {
    final next = AppLogger.fileBacked(directory: directory, header: header);
    await next._primary.init;

    final file = next._file;
    if (file != null) {
      pending.forEach(file.output);
    }

    return next;
  }

  /// The records this logger has buffered so far, oldest first.
  ///
  /// Used to replay the pre-frame log after the file sink is installed.
  List<OutputEvent> get bufferedEvents {
    final ring = _ring;
    if (ring == null) {
      return const <OutputEvent>[];
    }

    return List<OutputEvent>.of(ring.buffer);
  }

  final Logger _primary;
  final Logger? _console;
  final List<LogFilter> _filters;
  final MemoryOutput? _ring;
  final AdvancedFileOutput? _file;

  void trace(
    String message, {
    String tag = defaultTag,
    Map<String, Object?> fields = const <String, Object?>{},
    Object? error,
  }) {
    _log(Level.trace, message, (tag: tag, fields: fields, error: error));
  }

  void debug(
    String message, {
    String tag = defaultTag,
    Map<String, Object?> fields = const <String, Object?>{},
    Object? error,
  }) {
    _log(Level.debug, message, (tag: tag, fields: fields, error: error));
  }

  void info(
    String message, {
    String tag = defaultTag,
    Map<String, Object?> fields = const <String, Object?>{},
    Object? error,
  }) {
    _log(Level.info, message, (tag: tag, fields: fields, error: error));
  }

  void warn(
    String message, {
    String tag = defaultTag,
    Map<String, Object?> fields = const <String, Object?>{},
    Object? error,
  }) {
    _log(Level.warning, message, (tag: tag, fields: fields, error: error));
  }

  void error(
    String message, {
    String tag = defaultTag,
    Map<String, Object?> fields = const <String, Object?>{},
    Object? error,
  }) {
    _log(Level.error, message, (tag: tag, fields: fields, error: error));
    _dumpContext();
  }

  void fatal(
    String message, {
    String tag = defaultTag,
    Map<String, Object?> fields = const <String, Object?>{},
    Object? error,
  }) {
    _log(Level.fatal, message, (tag: tag, fields: fields, error: error));
    _dumpContext();
  }

  /// Completes when the underlying outputs have been initialized.
  Future<void> get ready => _primary.init;

  /// Records held in memory, oldest first.
  ///
  /// The native backend exposes its crash context ring here as well, but the
  /// diagnostic export reads the log file instead; the web backend has no file
  /// and uses this buffer.
  List<String> get diagnosticLines {
    final ring = _ring;
    if (ring == null) {
      return const <String>[];
    }

    return <String>[for (final event in ring.buffer) ...event.lines];
  }

  /// Switches between the default level and trace-level verbose logging.
  void setVerbose({required bool verbose}) {
    final level = verbose ? Level.trace : _defaultLevel;
    for (final filter in _filters) {
      filter.level = level;
    }

    info(
      'log level updated',
      tag: 'boot',
      fields: <String, Object?>{'verbose': verbose, 'level': level.name},
    );
  }

  /// Flushes and closes the file sink. Call before the process exits.
  Future<void> flush() async {
    try {
      await _file?.destroy();
    } on Object catch (_) {
      return;
    }
  }

  void _log(
    Level level,
    String message,
    ({String tag, Map<String, Object?> fields, Object? error}) data,
  ) {
    final record = LogMessage(
      tag: data.tag,
      text: redactPath(message),
      fields: _redactFields(data.fields),
    );
    final (error, stackTrace) = _splitError(data.error);

    _primary.log(level, record, error: error, stackTrace: stackTrace);

    final console = _console;
    if (console != null) {
      final previous = _suppressPrintCapture;
      _suppressPrintCapture = true;
      try {
        console.log(level, record, error: error, stackTrace: stackTrace);
      } finally {
        _suppressPrintCapture = previous;
      }
    }
  }

  /// Writes the buffered context into the file so a crash has a lead-up trail.
  static (Object?, StackTrace?) _splitError(Object? value) {
    if (value is CaughtError) {
      return (value.error, value.stackTrace);
    }
    return (value, null);
  }

  void _dumpContext() {
    final ring = _ring;
    final file = _file;
    if (ring == null || file == null || ring.buffer.isEmpty) {
      return;
    }

    final lines = <String>[
      '--- CONTEXT DUMP (${ring.buffer.length} entries) ---',
    ];
    for (final event in ring.buffer) {
      lines.addAll(event.lines);
    }
    lines.add('--- END CONTEXT DUMP ---');
    ring.buffer.clear();

    // Level.fatal belongs to writeImmediately, so this flushes immediately.
    file.output(OutputEvent(LogEvent(Level.fatal, 'context dump'), lines));
  }

  static Map<String, Object?> _redactFields(Map<String, Object?> fields) {
    if (fields.isEmpty) {
      return fields;
    }

    return fields.map(
      (key, value) => MapEntry<String, Object?>(key, _redactValue(value)),
    );
  }

  static Object? _redactValue(Object? value) {
    if (value is String) {
      return redactPath(value);
    }
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry<Object?, Object?>(key, _redactValue(item)),
      );
    }
    if (value is Iterable) {
      return value.map(_redactValue).toList();
    }
    return value;
  }
}
