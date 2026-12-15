import 'package:logger/logger.dart';

/// Structured payload carried through a [Logger] instance.
///
/// Rendering lives in [AppLogPrinter] so that every output (file, console,
/// ring buffer) receives identical, machine-readable content.
class LogMessage {
  const new({
    required this.tag,
    required this.text,
    this.fields = const <String, Object?>{},
  });

  final String tag;
  final String text;
  final Map<String, Object?> fields;
}

/// Formats records as single-line logfmt with a UTC ISO-8601 timestamp.
///
/// Example:
/// `2026-09-30T04:15:03.123Z INFO  boot      msg="app_ready" durMs=412`
///
/// Errors and stack traces are appended as indented follow-up lines so the
/// first line of every record stays greppable.
class _MessageParts {
  const new({
    required this.tag,
    required this.text,
    this.fields = const <String, Object?>{},
  });

  final String tag;
  final String text;
  final Map<String, Object?> fields;
}

class AppLogPrinter extends LogPrinter {
  new();

  static const Map<Level, String> _levelNames = <Level, String>{
    Level.trace: 'TRACE',
    Level.debug: 'DEBUG',
    Level.info: 'INFO',
    Level.warning: 'WARN',
    Level.error: 'ERROR',
    Level.fatal: 'FATAL',
  };

  @override
  List<String> log(LogEvent event) {
    final parts = _partsOf(event.message);
    return <String>[
      _header(event, parts) + _fieldSuffix(parts.fields),
      if (event.error != null) '    error: ${event.error}',
      ..._stackLines(event.stackTrace),
    ];
  }

  static String _fieldSuffix(Map<String, Object?> fields) {
    final buffer = StringBuffer();
    for (final entry in fields.entries) {
      final value = entry.value;
      if (value == null) {
        continue;
      }
      if (value is num || value is bool) {
        buffer.write(' ${entry.key}=$value');
      } else {
        buffer.write(' ${entry.key}="${_escape('$value')}"');
      }
    }
    return buffer.toString();
  }

  static _MessageParts _partsOf(Object? message) {
    if (message is LogMessage) {
      return _MessageParts(
        tag: message.tag,
        text: message.text,
        fields: message.fields,
      );
    }
    return _MessageParts(tag: 'app', text: '$message');
  }

  static String _header(LogEvent event, _MessageParts parts) {
    final level = (_levelNames[event.level] ?? event.level.name).padRight(5);
    return '${event.time.toUtc().toIso8601String()} $level '
        '${parts.tag.padRight(10)}msg="${_escape(parts.text)}"';
  }

  static List<String> _stackLines(StackTrace? stackTrace) {
    if (stackTrace == null) {
      return const <String>[];
    }
    return [for (final line in '$stackTrace'.trim().split('\n')) '    $line'];
  }

  static String _escape(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\r', '')
        .replaceAll('\n', r'\n');
  }
}
