import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/gate.dart';
import 'package:ssb_ci/src/static/static_gate.dart';
import 'package:test/test.dart';

const String _marker = '<!-- ssb-runner-static-analysis-report -->';

String _state(Map<String, String> stages) {
  final buffer = StringBuffer();
  stages.forEach((stage, status) {
    buffer.writeln('$stage\t$status\tdetail for $stage');
  });
  return buffer.toString();
}

Map<String, String> _prStages({String fixStatus = 'not_applicable'}) =>
    <String, String>{
      'format': 'pass',
      'analyze': 'pass',
      'independent-packages': 'pass',
      'actionlint': 'pass',
      'tool-tests': 'pass',
      'static-checks': 'pass',
      'share-protocol': 'pass',
      'fix-regression-test': fixStatus,
      'cloudflare': 'pass',
      'ruff': 'pass',
      'python-tests': 'pass',
    };

Map<String, String> _outcomes() => <String, String>{
  'base-fetch': 'success',
  'format': 'success',
  'analyze': 'success',
  'independent-packages': 'success',
  'actionlint': 'success',
  'tool-tests': 'success',
  'static-checks': 'success',
  'share-protocol': 'success',
  'fix-regression-test': 'success',
  'cloudflare': 'success',
  'ruff': 'success',
  'python-tests': 'success',
};

StaticGateFinalizer _finalizer(
  Map<String, String> stages,
  Map<String, String> outcomes, {
  String eventName = 'pull_request',
  String prTitle = 'feat(ci): example',
}) {
  return StaticGateFinalizer(
    state: GateState.parse(_state(stages)),
    stepOutcomes: outcomes,
    eventName: eventName,
    prTitle: prTitle,
  );
}

void main() {
  group('static gate finalizer', () {
    test('accepts all passing PR stages', () {
      final finalizer = _finalizer(_prStages(), _outcomes());
      expect(finalizer.blockers(), isEmpty);
    });

    test('accepts a non-PR run with skipped base fetch', () {
      final outcomes = _outcomes()..['base-fetch'] = 'skipped';
      final finalizer = _finalizer(_prStages(), outcomes, eventName: 'push');
      expect(finalizer.blockers(), isEmpty);
    });

    test('blocks a missing stage result', () {
      final stages = _prStages()..remove('ruff');
      final blockers = _finalizer(stages, _outcomes()).blockers();
      expect(blockers.join(), contains('Missing result'));
      expect(blockers.join(), contains('ruff'));
    });

    test('blocks a failed stage', () {
      final stages = _prStages()..['format'] = 'fail';
      final outcomes = _outcomes()..['format'] = 'failure';
      final blockers = _finalizer(stages, outcomes).blockers();
      expect(blockers.join(), contains('Stage `format` fail'));
    });

    test('blocks a pass record when the real step outcome failed', () {
      final outcomes = _outcomes()..['static-checks'] = 'failure';
      final blockers = _finalizer(_prStages(), outcomes).blockers();
      expect(
        blockers.join(),
        contains('Step `static-checks` outcome was failure'),
      );
    });

    test('blocks a skipped required step', () {
      final outcomes = _outcomes()..['actionlint'] = 'skipped';
      final blockers = _finalizer(_prStages(), outcomes).blockers();
      expect(blockers.join(), contains('actionlint'));
    });

    test('blocks a PR run without a base-fetch outcome', () {
      final outcomes = _outcomes()..remove('base-fetch');
      final blockers = _finalizer(_prStages(), outcomes).blockers();
      expect(blockers.join(), contains('base-fetch'));
    });

    test('ignores a skipped base-fetch outcome outside pull requests', () {
      final outcomes = _outcomes()..['base-fetch'] = 'skipped';
      final blockers = _finalizer(
        _prStages(),
        outcomes,
        eventName: 'workflow_call',
      ).blockers();
      expect(blockers, isEmpty);
    });

    test('requires the regression gate on fix PRs', () {
      final finalizer = _finalizer(
        _prStages(),
        _outcomes(),
        prTitle: 'fix(ui): correct label',
      );
      expect(finalizer.expectedStatusFor('fix-regression-test'), 'pass');
      expect(finalizer.blockers().join(), contains('fix-regression-test'));
    });

    test('accepts a passing regression gate on fix PRs', () {
      final finalizer = _finalizer(
        _prStages(fixStatus: 'pass'),
        _outcomes(),
        prTitle: 'fix(ui): correct label',
      );
      expect(finalizer.blockers(), isEmpty);
    });
  });

  group('static gate comment', () {
    test('renders the stage table, drift details and quality summary', () {
      final stages = _prStages()..['format'] = 'fail';
      final outcomes = _outcomes()..['format'] = 'failure';
      final finalizer = _finalizer(stages, outcomes);
      final blockers = finalizer.blockers();
      final comment = renderStaticGateComment(
        finalizer: finalizer,
        blockers: blockers,
        formatChangedFiles: const <String>['lib/a.dart', 'test/b_test.dart'],
        failedPackages: const <String>['tool/ci'],
        qualitySummary:
            '''
$_marker
## Static checks

| Check | Result |
| :--- | :--- |
| Hygiene | pass |
''',
        commitSha: 'abc123',
        runUrl: 'https://example.test/run/1',
      );

      expect(comment.startsWith('$_marker\n'), isTrue);
      expect(comment, contains('| `format` | fail | detail for format |'));
      expect(comment, contains('### Formatting drift'));
      expect(comment, contains('- `lib/a.dart`'));
      expect(comment, contains('### Failed independent Dart packages'));
      expect(comment, contains('- `tool/ci`'));
      expect(comment, contains('### Blocking failures'));
      expect(comment, contains('## Static checks'));
      expect(_marker.allMatches(comment).length, 1);
    });

    test('reports a missing quality summary', () {
      final finalizer = _finalizer(_prStages(), _outcomes());
      final comment = renderStaticGateComment(
        finalizer: finalizer,
        blockers: finalizer.blockers(),
        formatChangedFiles: const <String>[],
        failedPackages: const <String>[],
      );
      expect(comment, contains('All static analysis stages passed.'));
      expect(comment, contains('Quality report unavailable'));
    });
  });

  test('parseFormatChangedFiles extracts only changed file lines', () {
    final files = parseFormatChangedFiles('''
Changed lib/a.dart
Changed test/b_test.dart
Formatted 775 files (2 changed)
''');
    expect(files, <String>['lib/a.dart', 'test/b_test.dart']);
  });

  test('CLI exits non-zero and writes the comment on failures', () {
    final dir = Directory.systemTemp.createTempSync('ssb_static_gate_cli_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final stateFile = File(p.join(dir.path, 'stages.tsv'))
      ..writeAsStringSync(_state(_prStages()..remove('analyze')));
    final outcomesFile = File(p.join(dir.path, 'outcomes.tsv'))
      ..writeAsStringSync(
        _outcomes().entries
            .map((entry) => '${entry.key}\t${entry.value}\n')
            .join(),
      );
    final result = Process.runSync(Platform.resolvedExecutable, <String>[
      'run',
      'bin/static_gate.dart',
      '--repo',
      dir.path,
      '--state',
      stateFile.path,
      '--step-outcomes',
      outcomesFile.path,
      '--event-name',
      'pull_request',
      '--pr-title',
      'feat(ci): example',
    ]);
    expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
    final comment = File(
      p.join(dir.path, 'quality', 'report', 'static-gate-comment.md'),
    );
    expect(comment.existsSync(), isTrue);
    expect(comment.readAsStringSync(), contains(_marker));
    expect(comment.readAsStringSync(), contains('analyze'));
  });
}
