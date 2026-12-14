import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/config.dart';
import 'package:ssb_ci/src/lcov.dart';
import 'package:ssb_ci/src/metrics.dart';
import 'package:ssb_ci/src/report.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('lcov', () {
    test('parses DA and BRDA records and keeps branch totals', () {
      final lcov = LcovFile.parse('''
SF:/repo/lib/a.dart
DA:1,1
DA:2,0
BRDA:1,0,0,1
BRDA:1,0,1,-
BRDA:2,1,0,0
BRF:3
BRH:1
end_of_record
''', repoRoot: '/repo');
      expect(lcov.records, hasLength(1));
      final record = lcov.records.single;
      expect(record.path, 'lib/a.dart');
      expect(record.hitLines, 1);
      expect(record.totalBranches, 3);
      expect(record.hitBranches, 1);
    });

    test('round-trips branches through write and parse', () async {
      final dir = await Directory.systemTemp.createTemp('lcov_test_');
      final output = p.join(dir.path, 'lcov.info');
      LcovFile.parse('''
SF:lib/a.dart
DA:1,1
BRDA:1,0,0,0
BRDA:1,0,1,-
end_of_record
''', repoRoot: dir.path).write(output);
      final reread = LcovFile.read(output, repoRoot: dir.path);
      expect(reread.records.single.totalBranches, 2);
      expect(reread.records.single.hitBranches, 0);
    });
  });

  group('coverage config', () {
    test('requires structured exclusions', () {
      expect(
        () => CoverageThresholds.parse(
          loadYaml('mode: enforce\nexclude:\n  - "lib/**/*.g.dart"\n')
              as YamlMap,
        ),
        throwsFormatException,
      );
    });

    test('rejects an unknown exclusion category', () {
      expect(
        () => CoverageThresholds.parse(
          loadYaml('''
mode: enforce
exclude:
  - pattern: "lib/**/*.g.dart"
    category: whatever
    reason: "generated"
''') as YamlMap,
        ),
        throwsFormatException,
      );
    });

    test('parses branch, new-file and structured thresholds', () {
      final thresholds = CoverageThresholds.parse(
        loadYaml('''
mode: enforce
exclude:
  - pattern: "lib/**/*.g.dart"
    category: generated
    reason: "build_runner"
branch:
  min_percent: 90.0
new_files:
  min_percent: 100.0
total:
  min_percent: 97.0
''') as YamlMap,
      );
      expect(thresholds.branch.minPercent, 90);
      expect(thresholds.newFiles.minPercent, 100);
      expect(thresholds.excludePatterns, ['lib/**/*.g.dart']);
    });
  });

  group('new file coverage', () {
    test('flags uncovered lines and missing records', () async {
      final dir = await Directory.systemTemp.createTemp('new_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      final lcov = LcovFile([
        LcovRecord('lib/new.dart', {1: 1, 2: 0}, const []),
      ]);
      final result = newFileCoverage(
        repoRoot: dir.path,
        addedFiles: {'lib/new.dart', 'lib/missing.dart'},
        filteredLcov: lcov,
        excludes: const [],
      );
      expect(result.files.single.uncoveredLines, [2]);
      expect(result.missing, ['lib/missing.dart']);
      expect(result.stats.percent, 50);
    });

    test('skips an added library that only declares types', () async {
      final dir = await Directory.systemTemp.createTemp('new_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      final source = File(p.join(dir.path, 'lib', 'ports.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
typedef RawKeyHandler = bool Function(Object event);

enum Phase { resumed, paused }

abstract interface class Port {
  void attach();
}

const int limit = 1;
''');
      expect(source.existsSync(), isTrue);
      final result = newFileCoverage(
        repoRoot: dir.path,
        addedFiles: {'lib/ports.dart'},
        filteredLcov: LcovFile(const []),
        excludes: const [],
      );
      expect(result.missing, isEmpty);
    });

    test('skips an export-only barrel', () async {
      final dir = await Directory.systemTemp.createTemp('new_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      File(p.join(dir.path, 'lib', 'barrel.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync("export 'ports.dart';\n");
      final result = newFileCoverage(
        repoRoot: dir.path,
        addedFiles: {'lib/barrel.dart'},
        filteredLcov: LcovFile(const []),
        excludes: const [],
      );
      expect(result.missing, isEmpty);
    });

    test('skips a part of an excluded web-only library', () async {
      final dir = await Directory.systemTemp.createTemp('new_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      File(p.join(dir.path, 'lib', 'crash_web_widget.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
part of 'crash_web.dart';

class CrashWidget {
  void build() {}
}
''');
      final result = newFileCoverage(
        repoRoot: dir.path,
        addedFiles: {'lib/crash_web_widget.dart'},
        filteredLcov: LcovFile(const []),
        excludes: [Glob('lib/**/*_web.dart')],
      );
      expect(result.missing, isEmpty);
    });

    test('still flags an executable file without a record', () async {
      final dir = await Directory.systemTemp.createTemp('new_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      File(p.join(dir.path, 'lib', 'impl.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('int answer() => 42;\n');
      final result = newFileCoverage(
        repoRoot: dir.path,
        addedFiles: {'lib/impl.dart'},
        filteredLcov: LcovFile(const []),
        excludes: const [],
      );
      expect(result.missing, ['lib/impl.dart']);
    });
  });

  group('coverage report', () {
    test('fails the branch and new-file gates', () {
      final thresholds = CoverageThresholds.parse(
        loadYaml('''
mode: enforce
exclude: []
branch:
  min_percent: 90.0
new_files:
  min_percent: 100.0
total:
  min_percent: 97.0
''') as YamlMap,
      );
      final lcov = LcovFile([
        LcovRecord(
          'lib/a.dart',
          {1: 1, 2: 1},
          [LcovBranch(line: 1, block: 0, branch: 0, taken: 0)],
        ),
      ]);
      final report = buildReport(
        thresholds: thresholds,
        filteredLcov: lcov,
        diff: null,
        newFiles: NewFilesResult([
          const DiffFileResult(
            path: 'lib/a.dart',
            executableLines: 2,
            coveredLines: 1,
            uncoveredLines: [2],
          ),
        ], const []),
      );
      expect(report.branchGatePassed, isFalse);
      expect(report.newFilesGatePassed, isFalse);
      expect(report.misses.join(), contains('Branch coverage'));
      expect(report.misses.join(), contains('New-file coverage'));
    });

    test('passes when every gate is met', () {
      final thresholds = CoverageThresholds.parse(
        loadYaml('mode: enforce\nexclude: []\nbranch:\n  min_percent: 90.0')
            as YamlMap,
      );
      final lcov = LcovFile([
        LcovRecord(
          'lib/a.dart',
          {1: 1},
          [LcovBranch(line: 1, block: 0, branch: 0, taken: 1)],
        ),
      ]);
      final report = buildReport(
        thresholds: thresholds,
        filteredLcov: lcov,
        diff: null,
      );
      expect(report.branchGatePassed, isTrue);
      expect(report.misses, isEmpty);
    });
  });

  group('diff coverage', () {
    test('ignores non-executable added lines', () {
      final lcov = LcovFile([
        LcovRecord('lib/a.dart', {10: 1, 11: 0}, const []),
      ]);
      final result = diffCoverage(
        addedLines: {
          'lib/a.dart': {9, 10, 11},
        },
        filteredLcov: lcov,
        excludes: const <Glob>[],
      );
      expect(result.stats.total, 2);
      expect(result.files.single.uncoveredLines, [11]);
    });
  });
}
