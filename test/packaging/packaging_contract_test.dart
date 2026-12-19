// Fixtures for the L0 packaging contract (tool/packaging/packaging_contract.dart).
//
// Why these live in `flutter test` instead of a new job: the contract replaces a
// gate that used to be a handful of PowerShell regexes inside the installer smoke
// test, and a checker nobody checks is a new single point of failure. Every case
// here is a mutation of the real repository files, so the fixtures cannot drift
// into hand-written approximations of the templates.
//
// The real-configuration case also guards against false positives: if the
// checked-in templates stop passing, unrelated PRs would be blocked.

import 'package:flutter_test/flutter_test.dart';

import '../../tool/packaging/packaging_contract.dart';

const String _templatePath = 'windows/packaging/exe/installer.iss';
const String _windowsConfigPath = 'windows/packaging/exe/make_config.yaml';
const String _debConfigPath = 'linux/packaging/deb/make_config.yaml';
const String _appInfoPath = 'macos/Runner/Configs/AppInfo.xcconfig';

/// The values the real CI activation resolves (fastforge 0.6.14 ->
/// flutter_app_packager 0.6.13). Injected so the fixtures do not depend on a
/// pub cache being present; the real comparison runs in the contract job.
const GlobalFastforge _fastforge = GlobalFastforge(
  version: '0.6.14',
  lock: '''
packages:
  flutter_app_packager:
    dependency: transitive
    version: "0.6.13"
''',
);

void main() {
  const base = DiskRepo();

  test('the checked-in packaging configuration satisfies the contract', () {
    final errors = _errors(
      validatePackagingContract(base, fastforge: _fastforge),
    );
    expect(errors, isEmpty, reason: errors.join('\n'));
  });

  test('a wrapped statement that starts a line with "[" fails at its line', () {
    final template = base.read(_templatePath);
    // Restore the shape of run 43702798064: the argument array folded onto the
    // next line, which ISCC parses as a section header.
    final wrapped = template.replaceFirst(
      '  FVersionLabel.Caption := FmtMessage(\n'
          "    CustomMessage('UpgradeVersionLine'), [Prev, PackageVersion]);",
      "  FVersionLabel.Caption := FmtMessage(CustomMessage('UpgradeVersionLine'),\n"
          '    [Prev, PackageVersion]);',
    );
    expect(
      wrapped,
      isNot(template),
      reason: 'fixture did not apply; update the template excerpt',
    );
    // Derive the expected line from the mutated text: the contract is "reports
    // the continuation line", not "reports line 438". A hard-coded number goes
    // red whenever an unrelated edit shifts the template.
    final expectedLine =
        wrapped
            .split('\n')
            .indexWhere((line) => line.trimLeft().startsWith('[Prev')) +
        1;
    expect(
      expectedLine,
      greaterThan(0),
      reason: 'fixture did not apply; update the template excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{_templatePath: wrapped}),
      fastforge: _fastforge,
    );
    final reported = issues
        .where((issue) => issue.message.contains('Invalid section tag'))
        .toList();
    expect(reported, hasLength(1));
    expect(reported.single.file, _templatePath);
    expect(reported.single.line, expectedLine);
    expect(reported.single.toAnnotation(), contains('line=$expectedLine'));
  });

  test('an indented "[" ends a section, matching ISCC', () {
    // The trap in the old smoke script: it ended sections on `^\[`, so an
    // indented `[` was invisible to every check that read a section body.
    const fixture =
        '[Code]\n'
        '  Value := 1;\n'
        '  [Prev, PackageVersion]);\n'
        '  Unreachable := 2;\n'
        '[Setup]\n'
        'AppId=1\n';
    expect(sectionBodyLines(fixture, 'Code'), <String>['  Value := 1;']);
  });

  test('an unknown Liquid variable is reported with its name', () {
    final template = base
        .read(_templatePath)
        .replaceFirst('[Setup]', '[Setup]\nBogus={{BOGUS}}');
    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{_templatePath: template}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) => issue.message.contains('unknown Liquid variable {{BOGUS}}'),
      ),
      hasLength(1),
    );
  });

  test('a changed PRODUCT_NAME breaks the dmg layout', () {
    final appInfo = base
        .read(_appInfoPath)
        .replaceFirst(
          RegExp(r'^PRODUCT_NAME.*$', multiLine: true),
          'PRODUCT_NAME =  SSB Runner2 ',
        );
    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{_appInfoPath: appInfo}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.file == 'macos/packaging/dmg/make_config.yaml' &&
            issue.message.contains('SSB Runner.app'),
      ),
      isNotEmpty,
    );
  });

  test('a missing Japanese translation is reported per language', () {
    final template = base
        .read(_templatePath)
        .replaceFirst(
          RegExp(r'^japanese\.UpgradeTargetLine=.*$\n?', multiLine: true),
          '',
        );
    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{_templatePath: template}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.message.contains('"UpgradeTargetLine" has no "japanese"'),
      ),
      hasLength(1),
    );
  });

  test('a missing deb maintainer is reported', () {
    final deb = base
        .read(_debConfigPath)
        .replaceFirst(
          RegExp(r'^maintainer:\n(?:  .*\n)+', multiLine: true),
          '',
        );
    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{_debConfigPath: deb}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.file == _debConfigPath &&
            issue.message.contains('maintainer'),
      ),
      isNotEmpty,
    );
  });

  test('a display_name that drifts between platforms is reported', () {
    final config = base
        .read(_windowsConfigPath)
        .replaceFirst(
          RegExp(r'^display_name:\s*.*$', multiLine: true),
          'display_name: SSB Runner Dev',
        );
    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{_windowsConfigPath: config}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.message.contains('display_name differs across platforms'),
      ),
      hasLength(1),
    );
  });

  test('running validation on workflow_dispatch is rejected', () {
    const packagingPath = '.github/workflows/packaging.yml';
    final packaging = base.read(packagingPath);
    // Reintroduce the overlap: the validate job would dry-run every platform on
    // the same dispatch that packages one of them for real in release.yml.
    final mutated = packaging.replaceFirst(
      '    if: >-\n'
          "      (github.event_name == 'pull_request' && needs.packaging-contract.outputs.code == 'true') ||\n"
          "      github.event_name == 'merge_group'\n"
          '    runs-on: windows-latest',
      '    if: >-\n'
          "      (github.event_name == 'pull_request' && needs.packaging-contract.outputs.code == 'true') ||\n"
          "      github.event_name == 'merge_group' ||\n"
          "      github.event_name == 'workflow_dispatch'\n"
          '    runs-on: windows-latest',
    );
    expect(
      mutated,
      isNot(packaging),
      reason: 'fixture did not apply; update the packaging.yml excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{packagingPath: mutated}),
      fastforge: _fastforge,
    );
    final reported = issues
        .where(
          (issue) =>
              issue.message.contains('validate-packaging-windows') &&
              issue.message.contains('workflow_dispatch'),
        )
        .toList();
    expect(reported, hasLength(1));
    expect(reported.single.file, packagingPath);
    // Derive the expected line instead of hard-coding it: take the validate
    // block up to its own `runs-on`, then find the injected line inside it.
    final start = mutated.indexOf('  validate-packaging-windows:');
    final end = mutated.indexOf('    runs-on: windows-latest', start);
    final expectedLine =
        mutated
            .substring(start, end)
            .split('\n')
            .lastIndexWhere((line) => line.contains('workflow_dispatch')) +
        1 +
        '\n'.allMatches(mutated.substring(0, start)).length;
    expect(reported.single.line, expectedLine);
  });

  test('a target dropped from the release command leaves an orphan config', () {
    const releasePath = '.github/workflows/release.yml';
    final release = base.read(releasePath);
    // The package commands in release.yml are the single source of truth for the
    // release targets, so dropping one must surface linux/packaging/appimage as
    // a configuration nobody builds.
    final mutated = release.replaceFirst(
      '--targets=deb,appimage,zip',
      '--targets=deb,zip',
    );
    expect(
      mutated,
      isNot(release),
      reason: 'fixture did not apply; update the release.yml excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{releasePath: mutated}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.file == 'linux/packaging/appimage/make_config.yaml' &&
            issue.message.contains('orphan configuration'),
      ),
      hasLength(1),
    );
  });

  test('a release command that names an unknown target is rejected', () {
    const releasePath = '.github/workflows/release.yml';
    final release = base.read(releasePath);
    final mutated = release.replaceFirst('--targets=dmg', '--targets=dmg,pkg');
    expect(
      mutated,
      isNot(release),
      reason: 'fixture did not apply; update the release.yml excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{releasePath: mutated}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.file == 'macos/packaging/pkg/make_config.yaml' &&
            issue.message.contains('this config is missing'),
      ),
      hasLength(1),
    );
  });

  test('a macOS project config without the arm64 lock is reported', () {
    const projectPath = 'macos/Runner.xcodeproj/project.pbxproj';
    final project = base.read(projectPath);
    final mutated = project.replaceFirst(
      '33CC10FA2044A3C60003C045 /* Release */ = {\n'
          '\t\t\tisa = XCBuildConfiguration;\n'
          '\t\t\tbaseConfigurationReference = 7AFA3C8E1D35360C0083082E /* Release.xcconfig */;\n'
          '\t\t\tbuildSettings = {\n'
          '\t\t\t\tARCHS = arm64;\n'
          '\t\t\t\tEXCLUDED_ARCHS = x86_64;\n',
      '33CC10FA2044A3C60003C045 /* Release */ = {\n'
          '\t\t\tisa = XCBuildConfiguration;\n'
          '\t\t\tbaseConfigurationReference = 7AFA3C8E1D35360C0083082E /* Release.xcconfig */;\n'
          '\t\t\tbuildSettings = {\n',
    );
    expect(
      mutated,
      isNot(project),
      reason: 'fixture did not apply; update the project.pbxproj excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{projectPath: mutated}),
      fastforge: _fastforge,
    );
    final reported = issues
        .where(
          (issue) =>
              issue.file == projectPath &&
              issue.message.contains('project-level Release configuration'),
        )
        .toList();
    expect(reported, hasLength(2));
    expect(reported.first.message, contains('ARCHS = arm64;'));
    expect(reported.last.message, contains('EXCLUDED_ARCHS = x86_64;'));
  });

  test('dropping --artifact-name from package-macos is reported', () {
    const releasePath = '.github/workflows/release.yml';
    final release = base.read(releasePath);
    final mutated = release.replaceFirst(
      RegExp(r"\n\s+--artifact-name='[^']+'", multiLine: true),
      '',
    );
    expect(
      mutated,
      isNot(release),
      reason: 'fixture did not apply; update the release.yml excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{releasePath: mutated}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.file == releasePath &&
            issue.message.contains('--artifact-name'),
      ),
      hasLength(1),
    );
  });

  test('the legacy universal verifier is rejected', () {
    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{
        '.github/scripts/verify-macos-universal.sh': '',
      }),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) => issue.message.contains('legacy universal verification'),
      ),
      hasLength(1),
    );
  });

  test('a CI workflow that skips the arm64 verifier is reported', () {
    const ciPath = '.github/workflows/ci.yml';
    final ci = base.read(ciPath);
    final mutated = ci.replaceAll(
      'bash .github/scripts/verify-macos-arm64.sh',
      'true',
    );
    expect(
      mutated,
      isNot(ci),
      reason: 'fixture did not apply; update the ci.yml excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{ciPath: mutated}),
      fastforge: _fastforge,
    );
    expect(
      issues.where(
        (issue) =>
            issue.file == ciPath &&
            issue.message.contains('verify-macos-arm64.sh'),
      ),
      hasLength(1),
    );
  });

  test('dropping a deterministic diagnostic re-enables the retry loop', () {
    const scriptPath = '.github/scripts/package-windows.ps1';
    final script = base.read(scriptPath);
    final mutated = script.replaceFirst(
      r"'error C\d{4}:', 'Invalid section tag', 'Compile aborted'",
      r"'error C\d{4}:', 'Compile aborted'",
    );
    expect(
      mutated,
      isNot(script),
      reason: 'fixture did not apply; update the package-windows.ps1 excerpt',
    );

    final issues = validatePackagingContract(
      _OverlayRepo(base, <String, String>{scriptPath: mutated}),
      fastforge: _fastforge,
    );
    final reported = issues
        .where(
          (issue) =>
              issue.file == scriptPath &&
              issue.message.contains("'Invalid section tag'"),
        )
        .toList();
    expect(reported, hasLength(1));
  });
}

List<String> _errors(List<ContractIssue> issues) => issues
    .where((issue) => issue.severity == ContractSeverity.error)
    .map((issue) => issue.toString())
    .toList();

/// [RepoView] over the real working tree with selected files replaced, so each
/// fixture is a one-field mutation of the shipped configuration.
class _OverlayRepo implements RepoView {
  new(this.base, this.overrides);

  final RepoView base;
  final Map<String, String> overrides;

  @override
  String read(String path) => overrides[path] ?? base.read(path);

  @override
  bool exists(String path) => overrides.containsKey(path) || base.exists(path);

  @override
  bool isDirectory(String path) => base.isDirectory(path);

  @override
  List<String> listFiles(String directory) => base.listFiles(directory);

  @override
  List<String> listDirectories(String directory) =>
      base.listDirectories(directory);
}
