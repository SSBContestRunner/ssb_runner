import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/ratchet_guard.dart';
import 'package:test/test.dart';

import 'support.dart';

const String _staticPath = 'tool/ci/static_checks.yaml';
const String _coveragePath = 'tool/ci/coverage_thresholds.yaml';

/// A strict policy: every ledger empty, every ceiling at its final value.
String _strictStatic() => '''
complexity:
  max_cyclomatic: 10
  max_lines: 50
  frozen: []
architecture:
  allow: []
cycles:
  allowed: []
file_metrics:
  max_lines: 300
  frozen: []
''';

/// A strict coverage policy: enforcement plus one global floor.
String _strictCoverage() => '''
mode: enforce
total:
  min_percent: 97.0
''';

/// Commits [staticYaml] / [coverageYaml] and returns the new revision.
String _commitPolicy(GitRepo repo, String staticYaml, String coverageYaml) =>
    repo.commit({_staticPath: staticYaml, _coveragePath: coverageYaml});

StaticCheckResult _check(String root, String baseRef) => checkRatchet(
  repoRoot: root,
  baseRef: baseRef,
  staticConfigPath: _staticPath,
  coverageConfigPath: _coveragePath,
);

List<String> _messages(StaticCheckResult result) => [
  for (final finding in result.findings) finding.message,
];

void _expectFinding(StaticCheckResult result, String fragment) {
  expect(
    _messages(result).any((message) => message.contains(fragment)),
    isTrue,
    reason: 'expected a finding mentioning `$fragment`, got ${result.findings}',
  );
}

void main() {
  late GitRepo repo;

  setUp(() async {
    repo = await GitRepo.create();
  });

  tearDown(() {
    repo.delete();
  });

  group('ratchet', () {
    test('accepts an unchanged strict policy', () {
      final base = _commitPolicy(repo, _strictStatic(), _strictCoverage());
      _commitPolicy(
        repo,
        '${_strictStatic()}# reviewed\n',
        '${_strictCoverage()}# reviewed\n',
      );

      final result = _check(repo.root, base);
      expect(result.findings, isEmpty);
    });

    test('rejects a new architecture exception', () {
      final base = _commitPolicy(repo, _strictStatic(), _strictCoverage());
      _commitPolicy(repo, '''
complexity:
  max_cyclomatic: 10
  max_lines: 50
  frozen: []
architecture:
  allow:
    - path: "lib/audio/noise_bed.dart"
      owner: "@wafer-li"
      issue: "#160"
      expires: "2027-01-15"
cycles:
  allowed: []
file_metrics:
  max_lines: 300
  frozen: []
''', _strictCoverage());

      _expectFinding(_check(repo.root, base), 'architecture.allow');
    });

    test('rejects raising a complexity ceiling', () {
      final base = _commitPolicy(repo, _strictStatic(), _strictCoverage());
      _commitPolicy(
        repo,
        _strictStatic().replaceFirst(
          'max_cyclomatic: 10',
          'max_cyclomatic: 12',
        ),
        _strictCoverage(),
      );

      _expectFinding(_check(repo.root, base), 'complexity.max_cyclomatic');
    });

    test('rejects lowering a coverage floor', () {
      final base = _commitPolicy(repo, _strictStatic(), _strictCoverage());
      _commitPolicy(
        repo,
        _strictStatic(),
        _strictCoverage().replaceFirst(
          'min_percent: 97.0',
          'min_percent: 95.0',
        ),
      );

      _expectFinding(_check(repo.root, base), 'Coverage floor `total`');
    });

    test('rejects dropping coverage enforcement', () {
      final base = _commitPolicy(repo, _strictStatic(), _strictCoverage());
      _commitPolicy(
        repo,
        _strictStatic(),
        _strictCoverage().replaceFirst('mode: enforce', 'mode: report'),
      );

      _expectFinding(_check(repo.root, base), 'Coverage mode');
    });

    test('skips the guard while the base policy is not strict yet', () {
      final relaxed = _strictStatic().replaceFirst(
        'max_cyclomatic: 10',
        'max_cyclomatic: 12',
      );
      final base = _commitPolicy(repo, relaxed, 'mode: report\n');
      _commitPolicy(repo, _strictStatic(), _strictCoverage());

      final result = _check(repo.root, base);
      expect(result.findings, isEmpty);
      expect(result.notes.join(), contains('predates'));
    });
  });
}
