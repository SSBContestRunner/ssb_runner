import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/ci_workflow.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

String _findRepoRoot() {
  var current = Directory.current.absolute;
  while (true) {
    if (File(p.join(current.path, '.github/ci/change-filters.yml'))
        .existsSync()) {
      return current.path;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      throw StateError('cannot locate repository root');
    }
    current = parent;
  }
}

void _copyDirectory(Directory source, Directory destination) {
  destination.createSync(recursive: true);
  for (final entity in source.listSync()) {
    final target = p.join(destination.path, p.basename(entity.path));
    if (entity is Directory) {
      _copyDirectory(entity, Directory(target));
    } else if (entity is File) {
      File(entity.path).copySync(target);
    }
  }
}

class _Fixture {
  new(this.root);

  final String root;
  final String repoRoot = _findRepoRoot();

  static Future<_Fixture> create() async {
    final temp = await Directory.systemTemp.createTemp('ssb_ci_workflow_');
    final fixture = _Fixture(temp.path);
    _copyDirectory(
      Directory(p.join(fixture.repoRoot, '.github')),
      Directory(p.join(temp.path, '.github')),
    );
    return fixture;
  }

  String read(String relative) =>
      File(p.join(root, relative)).readAsStringSync();

  void write(String relative, String content) {
    final file = File(p.join(root, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  void delete() => Directory(root).deleteSync(recursive: true);

  List<String> messages() =>
      checkCiWorkflow(repoRoot: root).findings
          .map((finding) => finding.message)
          .toList();
}

void main() {
  test('the checked-in CI policy and workflows satisfy the contract', () {
    final result = checkCiWorkflow(repoRoot: _findRepoRoot());
    expect(
      result.findings.map((finding) => finding.toString()).toList(),
      isEmpty,
      reason: result.findings.map((finding) => finding.toString()).join('\n'),
    );
    expect(result.counts['tasks'], 11);
    expect(result.counts['groups'], 3);
  });

  test('CI Gate remains the unique top-level required check', () {
    final file = File(p.join(_findRepoRoot(), '.github/workflows/ci.yml'));
    final workflow = loadYaml(file.readAsStringSync()) as YamlMap;
    final jobs = workflow['jobs'] as YamlMap;
    expect(
      jobs.keys.where((key) => key.toString().startsWith('legacy-')),
      isEmpty,
    );
    final gate = jobs['ci-gate'] as YamlMap;
    expect(gate['name'], 'CI Gate');
    expect(
      jobs.values.whereType<YamlMap>().where((job) => job['name'] == 'CI Gate'),
      hasLength(1),
    );
    expect(gate, isNot(contains('uses')));
    expect(gate['if'], 'always() && !cancelled()');
    expect(
      gate['needs'],
      unorderedEquals(['change-detection', 'quality', 'compile', 'packaging']),
    );
  });

  test('a managed task missing from CI Gate needs is reported', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.delete);
    const ciPath = '.github/workflows/ci.yml';
    final ci = fixture.read(ciPath);
    final mutated = ci.replaceFirst('      - packaging\n', '');
    expect(mutated, isNot(ci));
    fixture.write(ciPath, mutated);
    expect(
      fixture.messages(),
      contains(contains('does not depend on group caller packaging')),
    );
  });

  test(
    'a task missing a plan switch or forcing merge_group is reported',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.delete);
      const compilePath = '.github/workflows/compile.yml';
      final compile = fixture.read(compilePath);
      final mutated = compile.replaceFirst(
        '    if: inputs.run_compile_macos\n',
        "    if: github.event_name == 'merge_group'\n",
      );
      expect(mutated, isNot(compile));
      fixture.write(compilePath, mutated);
      final messages = fixture.messages().join('\n');
      expect(messages, contains('forces merge_group execution'));
      expect(
        messages,
        contains('does not read plan input inputs.run_compile_macos'),
      );
    },
  );

  test('a new task without a job or action output is reported', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.delete);
    const policyPath = '.github/ci/change-filters.yml';
    final policy = fixture.read(policyPath);
    const added = '''
  new_task:
    name: New Task
    workflow: ci.yml
    job: new-task
    blocking: true
    events:
      - pull_request
    skip_on_docs: true
    depends_on: []
''';
    fixture.write(policyPath, '$policy\n$added');
    final messages = fixture.messages().join('\n');
    expect(messages, contains('missing job new-task'));
    expect(messages, contains('Change Detection does not expose run_new_task'));
    expect(messages, contains('detect-changes action does not declare output'));
  });

  test(
    'workflow paths-ignore drifting from the docs rule is reported',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.delete);
      const ciPath = '.github/workflows/ci.yml';
      final ci = fixture.read(ciPath);
      final mutated = ci.replaceFirst("      - 'img/**'\n", '');
      expect(mutated, isNot(ci));
      fixture.write(ciPath, mutated);
      expect(
        fixture.messages(),
        contains(contains('paths-ignore must exactly match docs.paths')),
      );
    },
  );

  test(
    'a reusable packaging workflow with a direct trigger is reported',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.delete);
      const path = '.github/workflows/packaging.yml';
      final packaging = fixture.read(path);
      final mutated = packaging.replaceFirst(
        'on:\n  workflow_call:\n',
        'on:\n  pull_request:\n  workflow_call:\n',
      );
      expect(mutated, isNot(packaging));
      fixture.write(path, mutated);
      expect(
        fixture.messages(),
        contains(contains('must only declare workflow_call')),
      );
    },
  );

  test('a remaining inline paths-filter step is reported', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.delete);
    const qualityPath = '.github/workflows/quality.yml';
    final quality = fixture.read(qualityPath);
    final mutated = quality.replaceFirst(
      '      - name: Checkout\n        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n\n      - name: Run the coverage gate',
      '      - name: Filter changed paths\n'
          '        uses: dorny/paths-filter@ceb8a2b8f2d89434be7ff52d3de7ec3738c5cc9d # v4.0.3\n'
          '        with:\n'
          '          filters: |\n'
          '            code:\n'
          "              - '**'\n"
          '      - name: Checkout\n'
          '        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n'
          '\n'
          '      - name: Run the coverage gate',
    );
    expect(mutated, isNot(quality));
    fixture.write(qualityPath, mutated);
    expect(
      fixture.messages(),
      contains(contains('still contains an inline path filter')),
    );
  });

  test('CI Gate using github.run_attempt or missing plan_artifact output is reported', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.delete);
    const ciPath = '.github/workflows/ci.yml';
    final ci = fixture.read(ciPath);
    final mutated = ci
        .replaceFirst(
          '      plan_artifact: \${{ steps.plan-artifact.outputs.name }}\n',
          '',
        )
        .replaceFirst(
          '          name: \${{ needs.change-detection.outputs.plan_artifact }}\n',
          '          name: ci-plan-\${{ github.run_id }}-\${{ github.run_attempt }}\n',
        );
    expect(mutated, isNot(ci));
    fixture.write(ciPath, mutated);
    final messages = fixture.messages().join('\n');
    expect(messages, contains('does not expose plan_artifact output'));
    expect(
      messages,
      contains(
        'does not download the plan artifact using '
        'needs.change-detection.outputs.plan_artifact',
      ),
    );
    expect(messages, contains('must not reference github.run_attempt'));
  });

  test('macOS fallback retry without abandoned or distinct runner pool is reported', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.delete);
    const packagingPath = '.github/workflows/packaging.yml';
    final packaging = fixture.read(packagingPath);
    final mutated = packaging.replaceFirst(
      "      (needs.validate-packaging-macos.result == 'cancelled' ||\n"
          "       needs.validate-packaging-macos.result == 'abandoned')\n"
          '    runs-on: macos-latest\n',
      "      needs.validate-packaging-macos.result == 'cancelled'\n"
          '    runs-on: macos-15\n',
    );
    expect(mutated, isNot(packaging));
    fixture.write(packagingPath, mutated);
    final messages = fixture.messages().join('\n');
    expect(
      messages,
      contains(
        'fallback retry job validate-packaging-macos-retry must trigger on '
        'both cancelled and abandoned primary results',
      ),
    );
    expect(
      messages,
      contains(
        'fallback retry job validate-packaging-macos-retry must use a '
        'different runs-on pool than validate-packaging-macos',
      ),
    );
  });

  test(
    'CI Gate fallback download step without abandoned is reported',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.delete);
      const ciPath = '.github/workflows/ci.yml';
      final ci = fixture.read(ciPath);
      final mutated = ci.replaceFirst(
        '      - name: Download compile fallback results\n'
            '        id: download-compile-fallback\n'
            '        if: >-\n'
            '          always() && !cancelled() &&\n'
            "          (needs.compile.result == 'abandoned' || needs.compile.result == 'cancelled')\n",
        '      - name: Download compile fallback results\n'
            '        id: download-compile-fallback\n'
            "        if: always() && !cancelled() && needs.compile.result == 'cancelled'\n",
      );
      expect(mutated, isNot(ci));
      fixture.write(ciPath, mutated);
      expect(
        fixture.messages(),
        contains(
          contains(
            'CI Gate step download-compile-fallback must handle both abandoned '
            'and cancelled group results',
          ),
        ),
      );
    },
  );
}
