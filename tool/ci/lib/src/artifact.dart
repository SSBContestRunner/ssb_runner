import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/lcov.dart';
import 'package:ssb_ci/src/metrics.dart';

/// Schema version of the report manifest written next to the coverage report.
const int coverageManifestSchemaVersion = 1;

/// File names used by the coverage gate and its consumers.
const String coverageManifestFileName = 'manifest.json';
const String coverageStatusFileName = 'report-status.json';
const String unavailableReportMarker = '<!-- ssb-runner-coverage-report -->';

/// SHA-256 hex digest of [file].
String sha256Hex(File file) {
  final digest = sha256.convert(file.readAsBytesSync());
  return digest.toString();
}

/// Machine-readable summary of one coverage report generation attempt.
class CoverageManifest {
  const new({
    required this.schemaVersion,
    required this.status,
    required this.reportValid,
    required this.commit,
    required this.misses,
    required this.thresholdsPassed,
    this.runId,
    this.runAttempt,
    this.baseRef,
    this.filteredLcovPath,
    this.filteredLcovSha256,
    this.filteredLcovBytes,
    this.records,
    this.totalLines,
    this.coveredLines,
    this.totalBranches,
    this.coveredBranches,
    this.generatedAt,
  });

  factory fromJson(Map<String, Object?> json) {
    final missesRaw = json['misses'];
    return CoverageManifest(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 0,
      status: json['status'] as String? ?? '',
      reportValid: json['report_valid'] as bool? ?? false,
      commit: json['commit'] as String? ?? '',
      runId: json['run_id'] as String?,
      runAttempt: json['run_attempt'] as String?,
      baseRef: json['base_ref'] as String?,
      filteredLcovPath: json['filtered_lcov_path'] as String?,
      filteredLcovSha256: json['filtered_lcov_sha256'] as String?,
      filteredLcovBytes: (json['filtered_lcov_bytes'] as num?)?.toInt(),
      records: (json['records'] as num?)?.toInt(),
      totalLines: (json['total_lines'] as num?)?.toInt(),
      coveredLines: (json['covered_lines'] as num?)?.toInt(),
      totalBranches: (json['total_branches'] as num?)?.toInt(),
      coveredBranches: (json['covered_branches'] as num?)?.toInt(),
      thresholdsPassed: json['thresholds_passed'] as bool? ?? false,
      misses: [
        if (missesRaw is List)
          for (final miss in missesRaw)
            if (miss is String) miss,
      ],
      generatedAt: json['generated_at'] as String?,
    );
  }

  factory read(String path) {
    final decoded = jsonDecode(File(path).readAsStringSync());
    if (decoded is! Map<String, Object?>) {
      throw FormatException('Coverage manifest is not a JSON object: $path');
    }
    return CoverageManifest.fromJson(decoded);
  }

  final int schemaVersion;

  /// One of `passed`, `threshold_failed` or `generation_failed`.
  final String status;
  final bool reportValid;
  final String commit;
  final String? runId;
  final String? runAttempt;
  final String? baseRef;
  final String? filteredLcovPath;
  final String? filteredLcovSha256;
  final int? filteredLcovBytes;
  final int? records;
  final int? totalLines;
  final int? coveredLines;
  final int? totalBranches;
  final int? coveredBranches;
  final bool thresholdsPassed;
  final List<String> misses;
  final String? generatedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': schemaVersion,
    'status': status,
    'report_valid': reportValid,
    'commit': commit,
    'run_id': runId,
    'run_attempt': runAttempt,
    'base_ref': baseRef,
    'filtered_lcov_path': filteredLcovPath,
    'filtered_lcov_sha256': filteredLcovSha256,
    'filtered_lcov_bytes': filteredLcovBytes,
    'records': records,
    'total_lines': totalLines,
    'covered_lines': coveredLines,
    'total_branches': totalBranches,
    'covered_branches': coveredBranches,
    'thresholds_passed': thresholdsPassed,
    'misses': misses,
    'generated_at': generatedAt,
  };
}

/// Validates that [content] is a complete, parseable LCOV file produced for
/// `lib/` sources.
///
/// The checks intentionally require executable lines and, when
/// [requireBranches] is set, branch records: the test job always runs with
/// `--branch-coverage`, so a missing or truncated branch section means the
/// report is incomplete and must never reach Sonar or Codecov.
List<String> validateProductionLcov({
  required String repoRoot,
  required String content,
  required bool requireBranches,
}) {
  final errors = <String>[];
  final trimmed = content.trim();
  if (trimmed.isEmpty) {
    return const <String>['LCOV file is empty'];
  }
  if (!_checkLcovShape(content, errors)) {
    return errors;
  }

  final LcovFile lcov;
  try {
    lcov = LcovFile.parse(content, repoRoot: repoRoot);
  } on FormatException catch (error) {
    errors.add('LCOV could not be parsed: ${error.message}');
    return errors;
  }

  if (lcov.records.isEmpty) {
    errors.add('LCOV contains no records for lib/ sources');
    return errors;
  }

  var totalLines = 0;
  var totalBranches = 0;
  for (final record in lcov.records) {
    final path = record.path;
    if (!path.startsWith('lib/')) {
      errors.add('LCOV record is outside lib/: $path');
      continue;
    }
    if (path.split('/').contains('..') || p.posix.normalize(path) != path) {
      errors.add('LCOV record path is not normalized: $path');
      continue;
    }
    final source = File(p.joinAll(<String>[repoRoot, ...path.split('/')]));
    if (!source.existsSync()) {
      errors.add('LCOV record points to a missing source file: $path');
    }
    if (record.lines.isEmpty) {
      if (sourceHasExecutableCode(repoRoot, path)) {
        errors.add('LCOV record has no executable line data: $path');
      }
      continue;
    }
    totalLines += record.lines.length;
    totalBranches += record.totalBranches;
    for (final entry in record.lines.entries) {
      if (entry.key <= 0 || entry.value < 0) {
        errors.add('LCOV record has an invalid line hit: $path:${entry.key}');
        break;
      }
    }
  }

  if (totalLines == 0) {
    errors.add('LCOV contains no executable line data');
  }
  if (requireBranches && totalBranches == 0) {
    errors.add('LCOV is missing expected branch coverage records (BRDA)');
  }
  return errors;
}

/// Rejects corrupted or truncated files that the tolerant line parser would
/// otherwise silently drop.
bool _checkLcovShape(String content, List<String> errors) {
  var hasRecord = false;
  var openRecord = false;
  var sawEnd = false;
  for (final rawLine in content.split('\n')) {
    final line = rawLine.trimRight();
    if (line.isEmpty) {
      continue;
    }
    if (line == 'end_of_record') {
      if (!openRecord) {
        errors.add('Unexpected end_of_record without SF record');
        return false;
      }
      openRecord = false;
      sawEnd = true;
      continue;
    }
    final isField =
        line.startsWith('TN:') ||
        line.startsWith('SF:') ||
        line.startsWith('DA:') ||
        line.startsWith('BRDA:') ||
        line.startsWith('LF:') ||
        line.startsWith('LH:') ||
        line.startsWith('BRF:') ||
        line.startsWith('BRH:') ||
        line.startsWith('FN:') ||
        line.startsWith('FNDA:') ||
        line.startsWith('FNF:') ||
        line.startsWith('FNH:');
    if (!isField) {
      errors.add('Unexpected LCOV line: "$line"');
      return false;
    }
    if (line.startsWith('SF:')) {
      if (openRecord) {
        errors.add('Nested SF record before end_of_record');
        return false;
      }
      openRecord = true;
      hasRecord = true;
    }
  }
  if (openRecord) {
    errors.add('LCOV file is truncated: missing end_of_record');
    return false;
  }
  if (!hasRecord || !sawEnd) {
    errors.add('LCOV file contains no complete SF record');
    return false;
  }
  return true;
}

/// Validates a downloaded coverage artifact before a scanner consumes it.
///
/// Checks both the manifest identity (commit, run, attempt) and the LCOV
/// content itself so a stale or corrupted artifact cannot produce a partial
/// Sonar scan.
List<String> validateCoverageArtifact({
  required String repoRoot,
  required String manifestPath,
  required String expectedCommit,
  String? expectedRunId,
  String? expectedRunAttempt,
  bool requireBranches = true,
  String? expectedLcovPath = 'coverage/lcov.filtered.info',
}) {
  final errors = <String>[];
  final manifestFile = File(manifestPath);
  if (!manifestFile.existsSync()) {
    return <String>['Coverage manifest not found: $manifestPath'];
  }

  final CoverageManifest manifest;
  try {
    manifest = CoverageManifest.read(manifestPath);
  } on Object catch (error) {
    return <String>['Coverage manifest could not be read: $error'];
  }

  if (manifest.schemaVersion != coverageManifestSchemaVersion) {
    errors.add(
      'Unsupported coverage manifest schema ${manifest.schemaVersion}',
    );
  }
  if (manifest.status == 'generation_failed' || !manifest.reportValid) {
    errors.add('Coverage report is not valid (status: ${manifest.status})');
  }
  if (manifest.commit != expectedCommit) {
    errors.add(
      'Coverage artifact commit ${manifest.commit} does not match '
      'expected $expectedCommit',
    );
  }
  if (expectedRunId != null &&
      expectedRunId.isNotEmpty &&
      manifest.runId != expectedRunId) {
    errors.add(
      'Coverage artifact run id ${manifest.runId} does not match '
      'expected $expectedRunId',
    );
  }
  if (expectedRunAttempt != null &&
      expectedRunAttempt.isNotEmpty &&
      manifest.runAttempt != expectedRunAttempt) {
    errors.add(
      'Coverage artifact run attempt ${manifest.runAttempt} does not match '
      'expected $expectedRunAttempt',
    );
  }

  final lcovPath = manifest.filteredLcovPath;
  if (lcovPath == null || lcovPath.isEmpty) {
    errors.add('Coverage manifest does not name its filtered LCOV file');
  } else {
    if (expectedLcovPath != null && lcovPath != expectedLcovPath) {
      errors.add(
        'Coverage manifest LCOV path $lcovPath does not match '
        'expected $expectedLcovPath',
      );
    }
    if (!lcovPath.startsWith('coverage/') ||
        lcovPath.split('/').contains('..') ||
        p.posix.normalize(lcovPath) != lcovPath) {
      errors.add('Coverage manifest LCOV path is unsafe: $lcovPath');
    } else {
      final lcovFile = File(
        p.joinAll(<String>[repoRoot, ...lcovPath.split('/')]),
      );
      if (!lcovFile.existsSync()) {
        errors.add('Filtered LCOV declared by manifest is missing: $lcovPath');
      } else {
        final digest = sha256Hex(lcovFile);
        if (manifest.filteredLcovSha256 != digest) {
          errors.add(
            'Filtered LCOV digest does not match the manifest '
            '(${manifest.filteredLcovSha256} != $digest)',
          );
        }
        if (manifest.filteredLcovBytes != null &&
            manifest.filteredLcovBytes != lcovFile.lengthSync()) {
          errors.add(
            'Filtered LCOV size ${lcovFile.lengthSync()} does not match the '
            'manifest (${manifest.filteredLcovBytes})',
          );
        }
        errors.addAll(
          validateProductionLcov(
            repoRoot: repoRoot,
            content: lcovFile.readAsStringSync(),
            requireBranches: requireBranches,
          ),
        );
      }
    }
  }
  return errors;
}

/// Parsed `sonar-project.properties` paths needed by the gate.
class SonarProperties {
  const new({
    required this.dartLcovPaths,
    required this.javascriptLcovPaths,
    required this.sources,
  });

  factory load(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      throw FormatException('Sonar properties not found: $path');
    }
    final values = <String, String>{};
    final lines = file.readAsStringSync().split('\n');
    var buffer = StringBuffer();
    for (final raw in lines) {
      final line = raw.trimRight();
      if (buffer.isNotEmpty) {
        buffer.write(' ');
      }
      if (line.endsWith(r'\')) {
        buffer.write(line.substring(0, line.length - 1).trimRight());
        continue;
      }
      buffer.write(line);
      final joined = buffer.toString();
      buffer = StringBuffer();
      final trimmed = joined.trim();
      if (trimmed.isEmpty ||
          trimmed.startsWith('#') ||
          trimmed.startsWith('!')) {
        continue;
      }
      final index = trimmed.indexOf('=');
      if (index <= 0) {
        continue;
      }
      values[trimmed.substring(0, index).trim()] = trimmed
          .substring(index + 1)
          .trim();
    }
    List<String> split(String key) => <String>[
      for (final part in (values[key] ?? '').split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    return SonarProperties(
      dartLcovPaths: split('sonar.dart.lcov.reportPaths'),
      javascriptLcovPaths: split('sonar.javascript.lcov.reportPaths'),
      sources: split('sonar.sources'),
    );
  }

  final List<String> dartLcovPaths;
  final List<String> javascriptLcovPaths;
  final List<String> sources;
}

/// Validates the Cloudflare coverage file against the paths declared in
/// `sonar-project.properties` before Sonar consumes both LCOV files.
List<String> validateCloudflareLcov({
  required String repoRoot,
  required String lcovPath,
  required String sonarPropertiesPath,
}) {
  final errors = <String>[];
  final SonarProperties properties;
  try {
    properties = SonarProperties.load(sonarPropertiesPath);
  } on FormatException catch (error) {
    return <String>[error.message];
  }

  if (!properties.dartLcovPaths.contains('coverage/lcov.filtered.info')) {
    errors.add(
      'sonar.dart.lcov.reportPaths must point at '
      'coverage/lcov.filtered.info',
    );
  }
  if (!properties.javascriptLcovPaths.contains('coverage/cloudflare.lcov')) {
    errors.add(
      'sonar.javascript.lcov.reportPaths must point at '
      'coverage/cloudflare.lcov',
    );
  }
  if (lcovPath != 'coverage/cloudflare.lcov') {
    errors.add('Unexpected Cloudflare LCOV path: $lcovPath');
  }

  final file = File(p.joinAll(<String>[repoRoot, ...lcovPath.split('/')]));
  if (!file.existsSync()) {
    errors.add('Cloudflare LCOV not found: $lcovPath');
    return errors;
  }
  final content = file.readAsStringSync();
  final trimmed = content.trim();
  if (trimmed.isEmpty) {
    errors.add('Cloudflare LCOV is empty');
    return errors;
  }
  final shapeErrors = <String>[];
  if (!_checkLcovShape(content, shapeErrors)) {
    errors.addAll(shapeErrors.map((e) => 'Cloudflare LCOV: $e'));
    return errors;
  }
  final lcov = LcovFile.parse(content, repoRoot: repoRoot);
  if (lcov.records.isEmpty) {
    errors.add('Cloudflare LCOV contains no source records');
    return errors;
  }
  final allowedRoots = properties.sources
      .where((source) => source.startsWith('deploy/cloudflare/'))
      .toList();
  for (final record in lcov.records) {
    final path = record.path;
    if (path.contains('..') || p.posix.normalize(path) != path) {
      errors.add('Cloudflare LCOV record path is not normalized: $path');
      continue;
    }
    final allowed = allowedRoots.any(
      (root) => path == root || path.startsWith('$root/'),
    );
    if (!allowed) {
      errors.add('Cloudflare LCOV record is outside sonar.sources: $path');
    }
    final source = File(p.joinAll(<String>[repoRoot, ...path.split('/')]));
    if (!source.existsSync()) {
      errors.add('Cloudflare LCOV points to a missing source file: $path');
    }
    if (record.lines.isEmpty) {
      errors.add('Cloudflare LCOV record has no executable lines: $path');
    }
  }
  return errors;
}

/// Summary written when a coverage report could not be produced for the
/// current commit, so the sticky comment never shows stale results as latest.
String buildUnavailableReportMarkdown({
  required String commit,
  required String reason,
  String? runUrl,
  String? runId,
  String? runAttempt,
}) {
  final buffer = StringBuffer()
    ..writeln(unavailableReportMarker)
    ..writeln('## Test coverage')
    ..writeln()
    ..writeln('**Commit:** `${commit.isEmpty ? 'unknown' : commit}`');
  if (runId != null && runId.isNotEmpty) {
    final attempt = runAttempt == null || runAttempt.isEmpty
        ? ''
        : ' (attempt $runAttempt)';
    buffer.writeln('**Run:** $runId$attempt');
  }
  buffer
    ..writeln()
    ..writeln('**Coverage report unavailable:** $reason')
    ..writeln()
    ..writeln(
      'No coverage result or artifact is published for this commit. '
      'See the job log for details.',
    );
  if (runUrl != null && runUrl.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('[Full run log]($runUrl)');
  }
  return buffer.toString();
}

/// Writes the unavailable summary and status into [reportDir].
void writeUnavailableReport({
  required String reportDir,
  required String commit,
  required String reason,
  String? runUrl,
  String? runId,
  String? runAttempt,
  String? baseRef,
}) {
  Directory(reportDir).createSync(recursive: true);
  final summary = buildUnavailableReportMarkdown(
    commit: commit,
    reason: reason,
    runUrl: runUrl,
    runId: runId,
    runAttempt: runAttempt,
  );
  File(p.join(reportDir, 'summary.md')).writeAsStringSync(summary);
  File(p.join(reportDir, 'pr-comment.md')).writeAsStringSync(summary);
  final status = CoverageManifest(
    schemaVersion: coverageManifestSchemaVersion,
    status: 'generation_failed',
    reportValid: false,
    commit: commit,
    runId: runId,
    runAttempt: runAttempt,
    baseRef: baseRef,
    thresholdsPassed: false,
    misses: const <String>[],
    generatedAt: DateTime.now().toUtc().toIso8601String(),
  );
  final json = const JsonEncoder.withIndent('  ').convert(status.toJson());
  File(p.join(reportDir, coverageStatusFileName)).writeAsStringSync(json);
  File(p.join(reportDir, coverageManifestFileName)).writeAsStringSync(json);
  final stepSummary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (stepSummary != null && stepSummary.isNotEmpty) {
    File(stepSummary).writeAsStringSync('$summary\n', mode: FileMode.append);
  }
}
