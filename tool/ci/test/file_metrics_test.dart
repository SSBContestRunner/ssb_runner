import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/file_metrics.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'support.dart';

/// A single function holding [statements] local declarations, so the fixture
/// has many logical lines but only one public declaration and one function.
String _source(int statements) => [
  'void f() {',
  for (var index = 0; index < statements; index++)
    '  final value$index = $index;',
  '}',
].join('\n');

FileMetricsPolicy _policy({
  int maxLines = 300,
  Map<String, FileLimit> frozen = const {},
}) => FileMetricsPolicy(
  maxLines: maxLines,
  maxFanout: 10,
  maxPublicApi: 10,
  maxFunctions: 30,
  minPublicSymbolUsagePercent: 80,
  stableFaninThreshold: 20,
  frozen: frozen,
);

void main() {
  group('file metrics frozen', () {
    test('parses frozen entries and defaults', () {
      final policy = FileMetricsPolicy.parse(
        loadYaml('''
max_lines: 300
frozen:
  - file: lib/a.dart
    lines: 320
    fanout: 12
    public_api: 11
    functions: 31
''') as YamlMap,
      );

      expect(policy.maxLines, 300);
      expect(policy.maxFanout, 10);
      expect(policy.maxPublicApi, 10);
      expect(policy.maxFunctions, 30);
      expect(policy.minPublicSymbolUsagePercent, 80);
      expect(policy.stableFaninThreshold, 20);
      expect(policy.frozen, hasLength(1));

      final limit = policy.frozen['lib/a.dart']!;
      expect(limit.file, 'lib/a.dart');
      expect(limit.lines, 320);
      expect(limit.fanout, 12);
      expect(limit.publicApi, 11);
      expect(limit.functions, 31);
    });

    test('keeps a frozen file at its recorded ceiling', () async {
      final source = _source(320);
      final lines = countEffectiveLines(source);
      final index = await indexFor({'lib/a.dart': source});
      final result = checkFileMetrics(
        index: index,
        scope: [Glob('lib/**')],
        policy: _policy(
          frozen: {
            'lib/a.dart': FileLimit(
              file: 'lib/a.dart',
              lines: lines,
              fanout: 0,
              publicApi: 0,
              functions: 0,
            ),
          },
        ),
        onMeasured: (_) {},
      );
      expect(result.findings, isEmpty);
    });

    test('fails when a frozen file grows beyond its ceiling', () async {
      final source = _source(320);
      final lines = countEffectiveLines(source);
      final index = await indexFor({'lib/a.dart': source});
      final result = checkFileMetrics(
        index: index,
        scope: [Glob('lib/**')],
        policy: _policy(
          frozen: {
            'lib/a.dart': FileLimit(
              file: 'lib/a.dart',
              lines: lines - 2,
              fanout: 0,
              publicApi: 0,
              functions: 0,
            ),
          },
        ),
        onMeasured: (_) {},
      );
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('grew beyond its frozen ceiling'),
      );
    });

    test('flags a stale entry for a file now under every limit', () async {
      final index = await indexFor({'lib/a.dart': _source(1)});
      final result = checkFileMetrics(
        index: index,
        scope: [Glob('lib/**')],
        policy: _policy(
          frozen: {
            'lib/a.dart': FileLimit(
              file: 'lib/a.dart',
              lines: 320,
              fanout: 12,
              publicApi: 11,
              functions: 31,
            ),
          },
        ),
        onMeasured: (_) {},
      );
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('under every limit now'),
      );
    });

    test('flags a stale entry for a missing file', () async {
      final index = await indexFor({'lib/a.dart': _source(1)});
      final result = checkFileMetrics(
        index: index,
        scope: [Glob('lib/**')],
        policy: _policy(
          frozen: {
            'lib/gone.dart': FileLimit(
              file: 'lib/gone.dart',
              lines: 320,
              fanout: 12,
              publicApi: 11,
              functions: 31,
            ),
          },
        ),
        onMeasured: (_) {},
      );
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('no such file any more'),
      );
    });
  });
}
