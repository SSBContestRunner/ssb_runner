import 'package:glob/glob.dart';

/// One violation reported by a high-level static check.
class StaticFinding {
  new({
    required this.check,
    required this.file,
    required this.message,
    this.line,
  });

  /// Short check id used in the summary and in the annotation tag.
  final String check;

  /// Repository-relative path the finding belongs to.
  final String file;

  /// 1-based line, when the check can point at one.
  final int? line;

  final String message;

  /// A GitHub Actions annotation, so the failure is visible on Files Changed.
  String get annotation {
    final location = line == null ? file : '$file,line=$line';
    return '::error file=$location::[$check] $message';
  }

  @override
  String toString() =>
      '$file${line == null ? '' : ':$line'}: [$check] $message';
}

/// The result of one check: findings plus non-blocking notes for the summary.
class StaticCheckResult {
  new({
    required this.name,
    required this.findings,
    this.notes = const <String>[],
    this.counts = const <String, int>{},
  });

  final String name;
  final List<StaticFinding> findings;

  /// Informational lines shown in the job summary, never affecting exit code.
  final List<String> notes;

  /// Headline numbers, e.g. `files` / `violations`.
  final Map<String, int> counts;

  bool get passed => findings.isEmpty;
}

/// A URI is "imported" by a directive; [glob] matched against either the raw
/// URI or the resolved repository path lets one list cover both
/// (`package:flutter/widgets.dart` and `lib/ui/**`).
bool matchesAnyUri(Glob glob, String uri, String? resolvedPath) {
  if (glob.matches(uri)) {
    return true;
  }
  return resolvedPath != null && glob.matches(resolvedPath);
}
