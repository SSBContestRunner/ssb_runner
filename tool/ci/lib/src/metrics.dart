import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/lcov.dart';

/// Covered / total executable lines for one scope.
class CoverageStats {
  const new(this.covered, this.total);

  static const empty = CoverageStats(0, 0);

  final int covered;
  final int total;

  double get percent => total == 0 ? 100 : covered * 100 / total;

  CoverageStats operator +(CoverageStats other) =>
      CoverageStats(covered + other.covered, total + other.total);
}

/// One entry of the per-directory floor table.
class DirectoryResult {
  const new({
    required this.path,
    required this.minPercent,
    required this.stats,
  });

  final String path;
  final double minPercent;
  final CoverageStats stats;

  bool get passed => stats.total == 0 || stats.percent >= minPercent;
}

/// One changed file of the PR diff that has at least one executable line.
class DiffFileResult {
  const new({
    required this.path,
    required this.executableLines,
    required this.coveredLines,
    required this.uncoveredLines,
  });

  final String path;
  final int executableLines;
  final int coveredLines;
  final List<int> uncoveredLines;

  CoverageStats get stats => CoverageStats(coveredLines, executableLines);
}

/// Dimension 1 result: the PR's own added executable lines.
class DiffResult {
  new(this.files);

  final List<DiffFileResult> files;

  CoverageStats get stats =>
      files.fold(CoverageStats.empty, (sum, file) => sum + file.stats);

  bool get hasUncoveredLines =>
      files.any((file) => file.uncoveredLines.isNotEmpty);
}

CoverageStats overallStats(LcovFile lcov) {
  var stats = CoverageStats.empty;
  for (final record in lcov.records) {
    stats += CoverageStats(record.hitLines, record.lines.length);
  }
  return stats;
}

List<DirectoryResult> directoryResults({
  required LcovFile lcov,
  required List<DirectoryThreshold> thresholds,
}) {
  return [
    for (final threshold in thresholds)
      DirectoryResult(
        path: threshold.path,
        minPercent: threshold.minPercent,
        stats: _statsUnder(lcov, threshold.path),
      ),
  ];
}

CoverageStats _statsUnder(LcovFile lcov, String directory) {
  final prefix = directory.endsWith('/') ? directory : '$directory/';
  var stats = CoverageStats.empty;
  for (final record in lcov.records) {
    if (record.path.startsWith(prefix)) {
      stats += CoverageStats(record.hitLines, record.lines.length);
    }
  }
  return stats;
}

/// Intersects the PR's added lines with the filtered LCOV records. Lines that
/// are not instrumented (comments, blanks, excluded files) never enter the
/// denominator.
DiffResult diffCoverage({
  required Map<String, Set<int>> addedLines,
  required LcovFile filteredLcov,
  required List<Glob> excludes,
}) {
  final records = filteredLcov.byPath;
  final results = <DiffFileResult>[];

  addedLines.forEach((path, lines) {
    if (!path.startsWith('lib/')) {
      return;
    }
    if (excludes.any((glob) => glob.matches(path))) {
      return;
    }
    final record = records[path];
    if (record == null) {
      return;
    }

    final executable = <int>[];
    final uncovered = <int>[];
    for (final line in lines.toList()..sort()) {
      final hits = record.lines[line];
      if (hits == null) {
        continue;
      }
      executable.add(line);
      if (hits == 0) {
        uncovered.add(line);
      }
    }

    if (executable.isEmpty) {
      return;
    }

    results.add(
      DiffFileResult(
        path: path,
        executableLines: executable.length,
        coveredLines: executable.length - uncovered.length,
        uncoveredLines: uncovered,
      ),
    );
  });

  results.sort((a, b) => a.path.compareTo(b.path));
  return DiffResult(results);
}

/// Covered / total conditional branches for one scope.
class BranchStats {
  const new(this.covered, this.total);

  static const empty = BranchStats(0, 0);

  final int covered;
  final int total;

  double get percent => total == 0 ? 100 : covered * 100 / total;

  BranchStats operator +(BranchStats other) =>
      BranchStats(covered + other.covered, total + other.total);
}

/// Dimension: branch coverage across the filtered LCOV.
BranchStats overallBranchStats(LcovFile lcov) {
  var stats = BranchStats.empty;
  for (final record in lcov.records) {
    stats += BranchStats(record.hitBranches, record.totalBranches);
  }
  return stats;
}

/// Dimension: every file the PR adds under `lib/` must be fully covered.
class NewFilesResult {
  new(this.files, this.missing);

  final List<DiffFileResult> files;

  /// Added files that never appear in the LCOV (not instrumented).
  final List<String> missing;

  CoverageStats get stats =>
      files.fold(CoverageStats.empty, (sum, file) => sum + file.stats);

  bool get hasUncoveredLines =>
      files.any((file) => file.uncoveredLines.isNotEmpty);
}

NewFilesResult newFileCoverage({
  required String repoRoot,
  required Set<String> addedFiles,
  required LcovFile filteredLcov,
  required List<Glob> excludes,
}) {
  final records = filteredLcov.byPath;
  final files = <DiffFileResult>[];
  final missing = <String>[];

  for (final path in addedFiles.toList()..sort()) {
    if (!path.startsWith('lib/')) {
      continue;
    }
    if (excludes.any((glob) => glob.matches(path))) {
      continue;
    }
    final record = records[path];
    if (record == null) {
      if (_isUninstrumentable(repoRoot, path, excludes)) {
        continue;
      }
      missing.add(path);
      continue;
    }
    final lines = record.lines.keys.toList()..sort();
    if (lines.isEmpty) {
      continue;
    }
    final uncovered = [
      for (final line in lines)
        if ((record.lines[line] ?? 0) == 0) line,
    ];
    files.add(
      DiffFileResult(
        path: path,
        executableLines: lines.length,
        coveredLines: lines.length - uncovered.length,
        uncoveredLines: uncovered,
      ),
    );
  }

  return NewFilesResult(files, missing);
}

/// Whether [path] contains executable Dart declarations.
///
/// A record for a declaration-only file (for example a `part` holding only
/// `static const` palette entries) legitimately has no `DA:` lines; a record
/// with no lines for executable code is incomplete.
bool sourceHasExecutableCode(String repoRoot, String path) {
  final file = File(p.joinAll(<String>[repoRoot, ...path.split('/')]));
  if (!file.existsSync()) {
    return true;
  }
  final String source;
  try {
    source = file.readAsStringSync();
  } on FileSystemException {
    return true;
  }
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  if (parsed.errors.isNotEmpty) {
    return true;
  }
  return parsed.unit.declarations.any(_declarationHasExecutableCode);
}

/// Whether [path] cannot produce an LCOV record at all.
///
/// Two cases are not a coverage gap and must not fail `new_files`:
///
/// * the library only declares types or re-exports symbols (`export`-only
///   barrels, typedefs, enums, abstract interfaces, `const` constants), so the
///   compiler emits no instrumentable line;
/// * the file is a `part` of an excluded library (the web-only crash widget is
///   a `part of` a `*_web.dart` library the Dart VM never compiles).
///
/// Anything else that is missing from the LCOV stays a failure: a new file with
/// executable code must be exercised by a test.
bool _isUninstrumentable(String repoRoot, String path, List<Glob> excludes) {
  final file = File(p.joinAll(<String>[repoRoot, ...path.split('/')]));
  if (!file.existsSync()) {
    return false;
  }
  final String source;
  try {
    source = file.readAsStringSync();
  } on FileSystemException {
    return false;
  }
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  if (parsed.errors.isNotEmpty) {
    return false;
  }

  for (final directive in parsed.unit.directives.whereType<PartOfDirective>()) {
    final uri = directive.uri?.stringValue;
    if (uri == null || uri.contains(':')) {
      continue;
    }
    final library = p.posix.normalize(p.posix.join(p.posix.dirname(path), uri));
    if (excludes.any((glob) => glob.matches(library))) {
      return true;
    }
  }

  return !parsed.unit.declarations.any(_declarationHasExecutableCode);
}

bool _declarationHasExecutableCode(CompilationUnitMember declaration) {
  return switch (declaration) {
    FunctionDeclaration() =>
      declaration.functionExpression.body is! EmptyFunctionBody,
    ClassDeclaration() => _membersHaveExecutableCode(declaration.body.members),
    MixinDeclaration() => _membersHaveExecutableCode(declaration.body.members),
    EnumDeclaration() => _membersHaveExecutableCode(declaration.body.members),
    ExtensionDeclaration() => _membersHaveExecutableCode(
      declaration.body.members,
    ),
    ExtensionTypeDeclaration() => _membersHaveExecutableCode(
      declaration.body.members,
    ),
    TopLevelVariableDeclaration() =>
      !declaration.variables.isConst &&
          declaration.variables.variables.any(
            (variable) => variable.initializer != null,
          ),
    _ => false,
  };
}

bool _membersHaveExecutableCode(NodeList<ClassMember> members) {
  return members.any((member) {
    return switch (member) {
      MethodDeclaration() => member.body is! EmptyFunctionBody,
      ConstructorDeclaration() => member.body is! EmptyFunctionBody,
      FieldDeclaration() =>
        !member.fields.isConst &&
            member.fields.variables.any(
              (variable) => variable.initializer != null,
            ),
      _ => false,
    };
  });
}
