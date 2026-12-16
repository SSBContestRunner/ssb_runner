import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/independent_packages.dart';
import 'package:test/test.dart';

const String _defaultAnalysisOptions = '''
analyzer:
  exclude:
    - tool/alpha/**
    - tool/beta/**
''';

const String _defaultAction = '''
name: Run static analysis
runs:
  using: composite
  steps:
    - name: Analyze the independent Dart packages
      id: analyze-independent
      shell: bash
      env:
        INDEPENDENT_PACKAGES: tool/alpha tool/beta
      run: echo analyze
    - name: Test the quality tooling
      id: tool-tests
      shell: bash
      env:
        TOOL_TEST_PACKAGES: tool/alpha
      run: echo test
''';

const String _defaultSecurity = r'''
jobs:
  osv-scanner:
    steps:
      - name: Scan lockfiles and generate SARIF
        run: |
          ./osv-scanner scan source \
            --lockfile=tool/alpha/pubspec.lock \
            --format=sarif
      - name: Write vulnerability summary
        run: |
          lockfiles = [
              "tool/alpha/pubspec.lock",
          ]
''';

class _Fixture {
  new(this.root);

  final String root;

  static Future<_Fixture> create({
    String? analysisOptions,
    String? action,
    String? security,
    bool alphaLock = true,
    bool alphaTest = true,
  }) async {
    final dir = await Directory.systemTemp.createTemp('ssb_independent_');
    return _Fixture(dir.path)..write({
      'analysis_options.yaml': analysisOptions ?? _defaultAnalysisOptions,
      '.github/actions/run-static-analysis/action.yml':
          action ?? _defaultAction,
      '.github/workflows/security.yml': security ?? _defaultSecurity,
      'tool/alpha/pubspec.yaml': 'name: alpha\n',
      'tool/beta/pubspec.yaml': 'name: beta\n',
      if (alphaLock) 'tool/alpha/pubspec.lock': 'packages: {}\n',
      if (alphaTest) 'tool/alpha/test/alpha_test.dart': 'void main() {}\n',
    });
  }

  void write(Map<String, String> files) {
    files.forEach((path, content) {
      final file = File(p.join(root, path));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
    });
  }

  void delete() => Directory(root).deleteSync(recursive: true);

  StaticCheckResult check() => checkIndependentPackages(repoRoot: root);
}

void _expectFinding(StaticCheckResult result, String file, String fragment) {
  final matched = result.findings.any(
    (finding) => finding.file == file && finding.message.contains(fragment),
  );
  expect(
    matched,
    isTrue,
    reason:
        'expected a finding in $file containing `$fragment`, '
        'got ${result.findings}',
  );
}

void main() {
  late _Fixture fixture;

  tearDown(() {
    fixture.delete();
  });

  test('accepts packages registered in all four places', () async {
    fixture = await _Fixture.create();
    final result = fixture.check();
    expect(result.findings, isEmpty);
    expect(result.passed, isTrue);
    expect(result.counts['packages'], 2);
  });

  test('flags a package missing from the root analyzer exclude list', () async {
    fixture = await _Fixture.create(
      analysisOptions: '''
analyzer:
  exclude:
    - tool/alpha/**
''',
    );
    _expectFinding(fixture.check(), 'analysis_options.yaml', 'tool/beta/**');
  });

  test('flags a package missing from the CI analyze list', () async {
    fixture = await _Fixture.create(
      action: _defaultAction.replaceFirst(
        'INDEPENDENT_PACKAGES: tool/alpha tool/beta',
        'INDEPENDENT_PACKAGES: tool/alpha',
      ),
    );
    _expectFinding(
      fixture.check(),
      '.github/actions/run-static-analysis/action.yml',
      'tool/beta',
    );
  });

  test('flags a package with tests missing from the CI test list', () async {
    fixture = await _Fixture.create(
      action: _defaultAction.replaceFirst(
        'TOOL_TEST_PACKAGES: tool/alpha',
        'TOOL_TEST_PACKAGES: tool/beta',
      ),
    );
    _expectFinding(
      fixture.check(),
      '.github/actions/run-static-analysis/action.yml',
      'tool/alpha',
    );
  });

  test('flags a lockfile missing from OSV-Scanner input and summary', () async {
    fixture = await _Fixture.create(
      security: r'''
jobs:
  osv-scanner:
    steps:
      - name: Scan lockfiles and generate SARIF
        run: |
          ./osv-scanner scan source \
            --format=sarif
      - name: Write vulnerability summary
        run: |
          lockfiles = [
              "pubspec.lock",
          ]
''',
    );
    final result = fixture.check();
    _expectFinding(
      result,
      '.github/workflows/security.yml',
      '--lockfile=tool/alpha/pubspec.lock',
    );
    _expectFinding(result, '.github/workflows/security.yml', 'lockfiles');
  });

  test('ignores pubspecs under build and .dart_tool', () async {
    fixture = (await _Fixture.create())
      ..write({
        'tool/ignored/build/pubspec.yaml': 'name: ignored\n',
        'tool/ignored/.dart_tool/pubspec.yaml': 'name: ignored\n',
      });
    final result = fixture.check();
    expect(result.findings, isEmpty);
    expect(result.counts['packages'], 2);
  });

  test('reports a missing configuration file', () async {
    fixture = await _Fixture.create();
    File(p.join(fixture.root, 'analysis_options.yaml')).deleteSync();
    _expectFinding(fixture.check(), 'analysis_options.yaml', 'missing');
  });
}
