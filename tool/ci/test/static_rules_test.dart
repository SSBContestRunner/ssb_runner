import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/expiry.dart';
import 'package:ssb_ci/src/static/file_metrics.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/public_api.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'support.dart';

void main() {
  group('file metrics', () {
    test('counts public API and functions', () async {
      final index = await indexFor({
        'lib/a.dart': '''
int publicOne() => 1;
int publicTwo() => 2;
int _private() => 3;
class PublicClass {
  int method() => 1;
  int get value => 1;
}
''',
      });
      final file = index.files['lib/a.dart']!;
      expect(countPublicApi(file.unit), 3);
      expect(countFunctions(file.unit), 5);
    });

    test('flags an oversized file', () async {
      final index = await indexFor({
        'lib/a.dart': List.filled(320, 'int value = 1;').join('\n'),
      });
      final result = checkFileMetrics(
        index: index,
        scope: [Glob('lib/**')],
        policy: FileMetricsPolicy(
          maxLines: 300,
          maxFanout: 10,
          maxPublicApi: 10,
          maxFunctions: 30,
          minPublicSymbolUsagePercent: 80,
          stableFaninThreshold: 20,
        ),
        onMeasured: (_) {},
      );
      expect(result.passed, isFalse);
    });
  });

  group('public api', () {
    test(
      'treats an extension as used because call sites never name it',
      () async {
        final index = await indexFor({
          'lib/a.dart':
              'extension Text on String { String shout() => this; }\n',
        });
        final result = checkPublicApi(
          index: index,
          scope: [Glob('lib/**')],
          policy: PublicApiPolicy(
            minUsagePercent: 80,
            stableFaninThreshold: 20,
          ),
        );
        expect(result.findings, isEmpty);
      },
    );

    test('ignores the lib/main.dart entry point', () async {
      final index = await indexFor({'lib/main.dart': 'void main() {}\n'});
      final result = checkPublicApi(
        index: index,
        scope: [Glob('lib/**')],
        policy: PublicApiPolicy(minUsagePercent: 80, stableFaninThreshold: 20),
      );
      expect(result.findings, isEmpty);
    });

    test('reports an unused barrel export', () async {
      final index = await indexFor({
        'lib/a.dart': 'class Foo {}\n',
        'lib/barrel.dart': "export 'a.dart';\n",
      });
      final result = checkPublicApi(
        index: index,
        scope: [Glob('lib/**')],
        policy: PublicApiPolicy(minUsagePercent: 0, stableFaninThreshold: 20),
      );
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('Export of `Foo`'),
      );
    });

    test('compares stable signatures without reading the body', () async {
      final repo = await GitRepo.create();
      addTearDown(repo.delete);
      const api = '''
/// A dialog.
class Dialog {
  /// Builds the body.
  String build(String title) {
    return title;
  }
}
''';
      final baseRef = repo.commit({
        'lib/api.dart': api,
        'lib/user.dart': "import 'api.dart';\nfinal dialog = Dialog();\n",
      });

      StaticCheckResult compare() => checkPublicApi(
        index: RepoIndex.load(
          repoRoot: repo.root,
          roots: const ['lib'],
          excludePatterns: const [],
        ),
        scope: [Glob('lib/**')],
        policy: PublicApiPolicy(minUsagePercent: 0, stableFaninThreshold: 1),
        baseRef: baseRef,
      );

      repo.write({
        'lib/api.dart': api.replaceFirst(
          'return title;',
          'return title.trim();',
        ),
      });
      expect(compare().findings.map((finding) => finding.message), isEmpty);

      repo.write({
        'lib/api.dart': api.replaceFirst(
          'String build(String title)',
          'String build(String title, int depth)',
        ),
      });
      expect(
        compare().findings.map((finding) => finding.message).join(),
        contains('signature changed'),
      );
    });

    test('follows part directives when comparing stable signatures', () async {
      final repo = await GitRepo.create();
      addTearDown(repo.delete);
      const apiPart = '''
part of 'api.dart';

/// A dialog.
class Dialog {
  /// Builds the body.
  String build(String title) {
    return title;
  }
}
''';
      final baseRef = repo.commit({
        'lib/api.dart': "part 'api_part.dart';\n\nint apiVersion() => 1;\n",
        'lib/api_part.dart': apiPart,
        'lib/user.dart': "import 'api.dart';\nfinal dialog = Dialog();\n",
      });

      StaticCheckResult compare() => checkPublicApi(
        index: RepoIndex.load(
          repoRoot: repo.root,
          roots: const ['lib'],
          excludePatterns: const [],
        ),
        scope: [Glob('lib/**')],
        policy: PublicApiPolicy(minUsagePercent: 0, stableFaninThreshold: 1),
        baseRef: baseRef,
      );

      repo.write({
        'lib/api_part.dart': apiPart.replaceFirst(
          'String build(String title)',
          'String build(String title, int depth)',
        ),
      });
      expect(
        compare().findings.map((finding) => finding.message).join(),
        contains('signature changed'),
      );
    });

    test(
      'follows export directives when comparing stable signatures',
      () async {
        final repo = await GitRepo.create();
        addTearDown(repo.delete);
        const impl = '''
/// A dialog.
class Dialog {
  /// Builds the body.
  String build(String title) {
    return title;
  }
}
''';
        final baseRef = repo.commit({
          'lib/api.dart': "export 'impl.dart';\n",
          'lib/impl.dart': impl,
          'lib/user.dart': "import 'api.dart';\nfinal dialog = Dialog();\n",
        });

        StaticCheckResult compare() => checkPublicApi(
          index: RepoIndex.load(
            repoRoot: repo.root,
            roots: const ['lib'],
            excludePatterns: const [],
          ),
          scope: [Glob('lib/**')],
          policy: PublicApiPolicy(minUsagePercent: 0, stableFaninThreshold: 1),
          baseRef: baseRef,
        );

        repo.write({
          'lib/impl.dart': impl.replaceFirst(
            'String build(String title)',
            'String build(String title, int depth)',
          ),
        });
        expect(
          compare().findings.map((finding) => finding.message).join(),
          contains('signature changed'),
        );
      },
    );

    test('skips stable comparison when the base policy has no guard', () async {
      final repo = await GitRepo.create();
      addTearDown(repo.delete);
      const api = '''
/// A dialog.
class Dialog {
  /// Builds the body.
  String build(String title) {
    return title;
  }
}
''';
      final baseRef = repo.commit({
        'tool/ci/static_checks.yaml': 'file_metrics:\n  max_lines: 300\n',
        'lib/api.dart': api,
        'lib/user.dart': "import 'api.dart';\nfinal dialog = Dialog();\n",
      });

      StaticCheckResult compare() => checkPublicApi(
        index: RepoIndex.load(
          repoRoot: repo.root,
          roots: const ['lib'],
          excludePatterns: const [],
        ),
        scope: [Glob('lib/**')],
        policy: PublicApiPolicy(minUsagePercent: 0, stableFaninThreshold: 1),
        baseRef: baseRef,
      );

      repo.write({
        'lib/api.dart': api.replaceFirst(
          'String build(String title)',
          'String build(String title, int depth)',
        ),
      });
      final result = compare();
      expect(result.findings, isEmpty);
      expect(result.notes.join(), contains('skipped'));
    });
  });

  group('expiry', () {
    test('rejects an expired exception', () {
      final findings = <StaticFinding>[];
      final notes = <String>[];
      final meta = ExceptionMeta.parse(
        yaml: loadYaml(
          'owner: "@wafer-li"\nissue: "#1"\nexpires: "2020-01-01"',
        ) as YamlMap,
        file: 'tool/ci/static_checks.yaml',
        rule: 'domain_layer',
        asOf: DateTime.utc(2026),
        maxDays: 90,
        findings: findings,
        notes: notes,
      );
      expect(meta, isNull);
      expect(findings, isNotEmpty);
    });

    test('rejects an exception beyond the window', () {
      final findings = <StaticFinding>[];
      final meta = ExceptionMeta.parse(
        yaml: loadYaml(
          'owner: "@wafer-li"\nissue: "#1"\nexpires: "2027-01-01"',
        ) as YamlMap,
        file: 'tool/ci/static_checks.yaml',
        rule: 'domain_layer',
        asOf: DateTime.utc(2026),
        maxDays: 90,
        findings: findings,
        notes: <String>[],
      );
      expect(meta, isNull);
      expect(findings, isNotEmpty);
    });

    test('accepts an in-window exception and warns near expiry', () {
      final findings = <StaticFinding>[];
      final notes = <String>[];
      final meta = ExceptionMeta.parse(
        yaml: loadYaml(
          'owner: "@wafer-li"\nissue: "#1"\nexpires: "2026-01-10"',
        ) as YamlMap,
        file: 'tool/ci/static_checks.yaml',
        rule: 'domain_layer',
        asOf: DateTime.utc(2026),
        maxDays: 90,
        findings: findings,
        notes: notes,
      );
      expect(findings, isEmpty);
      expect(meta, isNotNull);
      expect(notes, isNotEmpty);
    });
  });
}
