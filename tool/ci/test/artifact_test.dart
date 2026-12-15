import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/artifact.dart';
import 'package:test/test.dart';

String _filteredLcov({bool branch = true}) {
  return '''
TN:
SF:lib/a.dart
DA:1,1
DA:2,0
${branch ? 'BRDA:1,0,0,1\nBRDA:2,0,0,0\n' : ''}LF:2
LH:1
${branch ? 'BRF:2\nBRH:1\n' : ''}end_of_record
''';
}

void main() {
  group('production LCOV validation', () {
    late Directory repo;

    setUp(() async {
      repo = await Directory.systemTemp.createTemp('artifact_test_');
      File(p.join(repo.path, 'lib', 'a.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('void a() {}\n');
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('accepts a complete filtered LCOV with branch records', () {
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: _filteredLcov(),
          requireBranches: true,
        ),
        isEmpty,
      );
    });

    test('rejects missing branch records when branches are gated', () {
      final errors = validateProductionLcov(
        repoRoot: repo.path,
        content: _filteredLcov(branch: false),
        requireBranches: true,
      );
      expect(errors.join(), contains('BRDA'));
    });

    test('rejects missing/truncated/corrupt LCOV content', () {
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: '',
          requireBranches: true,
        ),
        isNotEmpty,
      );
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: 'SF:lib/a.dart\nDA:1,1\n',
          requireBranches: false,
        ).join(),
        contains('truncated'),
      );
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: 'garbage\nend_of_record\n',
          requireBranches: false,
        ).join(),
        contains('Unexpected LCOV line'),
      );
    });

    test('rejects records outside lib or without executable lines', () {
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: 'TN:\nSF:test/a_test.dart\nDA:1,1\nend_of_record\n',
          requireBranches: false,
        ).join(),
        contains('outside lib/'),
      );
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: 'TN:\nSF:lib/a.dart\nLF:0\nend_of_record\n',
          requireBranches: false,
        ).join(),
        contains('no executable line data'),
      );
    });

    test('allows a declaration-only part record with no DA lines', () {
      File(p.join(repo.path, 'lib', 'colors.dart')).writeAsStringSync('''
part of 'a.dart';
abstract final class Colors {
  static const blue = 1;
}
''');
      expect(
        validateProductionLcov(
          repoRoot: repo.path,
          content: '''
TN:
SF:lib/a.dart
DA:1,1
LF:1
LH:1
end_of_record
TN:
SF:lib/colors.dart
LF:0
end_of_record
''',
          requireBranches: false,
        ),
        isEmpty,
      );
    });
  });

  group('coverage artifact manifest validation', () {
    late Directory repo;
    late String lcovPath;

    setUp(() async {
      repo = await Directory.systemTemp.createTemp('artifact_manifest_test_');
      File(p.join(repo.path, 'lib', 'a.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('void a() {}\n');
      lcovPath = p.join(repo.path, 'coverage', 'lcov.filtered.info');
      File(lcovPath)
        ..createSync(recursive: true)
        ..writeAsStringSync(_filteredLcov());
    });

    tearDown(() => repo.deleteSync(recursive: true));

    CoverageManifest writeManifest({
      String commit = 'abc123',
      String runId = '42',
      String runAttempt = '1',
      String? digest,
      String status = 'passed',
    }) {
      final manifest = CoverageManifest(
        schemaVersion: coverageManifestSchemaVersion,
        status: status,
        reportValid: status != 'generation_failed',
        commit: commit,
        runId: runId,
        runAttempt: runAttempt,
        filteredLcovPath: 'coverage/lcov.filtered.info',
        filteredLcovSha256: digest ?? sha256Hex(File(lcovPath)),
        filteredLcovBytes: File(lcovPath).lengthSync(),
        thresholdsPassed: true,
        misses: const <String>[],
      );
      final manifestPath = p.join(
        repo.path,
        'coverage',
        'report',
        coverageManifestFileName,
      );
      File(manifestPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(manifest.toJson()));
      return manifest;
    }

    List<String> validate() => validateCoverageArtifact(
      repoRoot: repo.path,
      manifestPath: p.join(
        repo.path,
        'coverage',
        'report',
        coverageManifestFileName,
      ),
      expectedCommit: 'abc123',
      expectedRunId: '42',
      expectedRunAttempt: '1',
    );

    test('accepts a matching manifest, digest and LCOV', () {
      writeManifest();
      expect(validate(), isEmpty);
    });

    test('rejects a missing manifest', () {
      expect(validate().join(), contains('not found'));
    });

    test('rejects wrong commit, run and attempt identity', () {
      writeManifest(commit: 'other', runId: '7', runAttempt: '2');
      final errors = validate().join('\n');
      expect(errors, contains('does not match expected abc123'));
      expect(errors, contains('run id 7'));
      expect(errors, contains('run attempt 2'));
    });

    test('rejects a digest mismatch after corruption', () {
      writeManifest(digest: List<String>.filled(64, '0').join());
      expect(validate().join(), contains('digest does not match'));
    });

    test('rejects an incomplete generation-failed manifest', () {
      writeManifest(status: 'generation_failed');
      expect(validate().join(), contains('not valid'));
    });

    test('rejects a truncated LCOV even when digest matches', () {
      File(lcovPath).writeAsStringSync('TN:\nSF:lib/a.dart\nDA:1,1\n');
      writeManifest();
      expect(validate().join(), contains('truncated'));
    });
  });

  group('Cloudflare LCOV and Sonar configuration validation', () {
    late Directory repo;

    String properties({String dart = 'coverage/lcov.filtered.info'}) =>
        '''
sonar.sources=lib,deploy/cloudflare/crash-proxy/src,deploy/cloudflare/scripts,tool
sonar.dart.lcov.reportPaths=$dart
sonar.javascript.lcov.reportPaths=coverage/cloudflare.lcov
''';

    setUp(() async {
      repo = await Directory.systemTemp.createTemp('sonar_inputs_test_');
      File(p.join(repo.path, 'deploy', 'cloudflare', 'scripts', 'sync.mjs'))
        ..createSync(recursive: true)
        ..writeAsStringSync('export const x = 1;\n');
      File(p.join(repo.path, 'sonar-project.properties'))
          .writeAsStringSync(properties());
      File(p.join(repo.path, 'coverage', 'cloudflare.lcov'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
TN:
SF:deploy/cloudflare/scripts/sync.mjs
FN:1,sync
FNDA:1,sync
FNF:1
FNH:1
DA:1,1
LF:1
LH:1
end_of_record
''');
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('accepts matching Sonar paths and Cloudflare records', () {
      expect(
        validateCloudflareLcov(
          repoRoot: repo.path,
          lcovPath: 'coverage/cloudflare.lcov',
          sonarPropertiesPath: p.join(repo.path, 'sonar-project.properties'),
        ),
        isEmpty,
      );
    });

    test('rejects missing or mismatched Sonar paths', () {
      File(p.join(repo.path, 'sonar-project.properties'))
          .writeAsStringSync(properties(dart: 'coverage/other.info'));
      final errors = validateCloudflareLcov(
        repoRoot: repo.path,
        lcovPath: 'coverage/cloudflare.lcov',
        sonarPropertiesPath: p.join(repo.path, 'sonar-project.properties'),
      );
      expect(errors.join(), contains('coverage/lcov.filtered.info'));
    });

    test('rejects Cloudflare records outside sonar.sources or files', () {
      File(p.join(repo.path, 'sonar-project.properties')).writeAsStringSync('''
sonar.sources=lib,deploy/cloudflare/scripts
sonar.dart.lcov.reportPaths=coverage/lcov.filtered.info
sonar.javascript.lcov.reportPaths=coverage/cloudflare.lcov
''');
      File(p.join(repo.path, 'deploy', 'cloudflare', 'other', 'x.mjs'))
        ..createSync(recursive: true)
        ..writeAsStringSync('export const y = 2;\n');
      File(p.join(repo.path, 'coverage', 'cloudflare.lcov'))
          .writeAsStringSync('''
TN:
SF:deploy/cloudflare/scripts/missing.mjs
DA:1,1
end_of_record
TN:
SF:deploy/cloudflare/other/x.mjs
DA:1,1
end_of_record
''');
      final errors = validateCloudflareLcov(
        repoRoot: repo.path,
        lcovPath: 'coverage/cloudflare.lcov',
        sonarPropertiesPath: p.join(repo.path, 'sonar-project.properties'),
      ).join('\n');
      expect(errors, contains('outside sonar.sources'));
      expect(errors, contains('missing source file'));
    });
  });

  group('unavailable report summary', () {
    test('marks the current commit and reason instead of stale data', () {
      final markdown = buildUnavailableReportMarkdown(
        commit: 'deadbeef',
        reason: 'tests failed',
        runUrl: 'https://example.test/run/1',
      );
      expect(markdown, contains(unavailableReportMarker));
      expect(markdown, contains('`deadbeef`'));
      expect(markdown, contains('tests failed'));
      expect(markdown, contains('No coverage result or artifact'));
    });
  });
}
