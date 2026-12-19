// L0 of the packaging verification layer: static contracts over the three
// platforms' packaging configuration.
//
// Why this exists: the makers (make_config.yaml, Liquid templates, language
// files, appdmg layout, deb fields) are only executed on a tag, so every
// packaging mistake is discovered at release time. CI run 43702798064 lost 17
// minutes to a single `[` that started a continuation line and was parsed as a
// section tag by ISCC. This file is the seconds-level gate that catches that
// class of error before a build runs (docs/research/
// ci-run-43702798064-failure-analysis.md, sections 4.5-4.6).
//
// The checks are pure functions over a [RepoView] so the fixtures under
// test/packaging can exercise them without touching the real repository. The
// CLI wrapper lives in tool/packaging/validate_packaging.dart.
//
// Nothing here re-implements a maker: L0 only reads text. Anything that needs a
// real tool (ISCC, dpkg-deb, appdmg) belongs to L1-L3 in dry_run_packaging.dart.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Where the fastforge global activation keeps its resolved dependencies.
const String kFastforgeGlobalLockPath =
    '~/.pub-cache/global_packages/fastforge/pubspec.lock';

/// Where the fastforge global activation keeps its package config (used to read
/// the activated fastforge version itself).
const String kFastforgePackageConfigPath =
    '~/.pub-cache/global_packages/fastforge/.dart_tool/package_config.json';

/// Fastforge pulls in flutter_app_packager through unified_distributor.
/// The dry run must pin the same packager version as a fresh CI activation.
const String _expectedFastforgeVersion = '0.6.14';

/// The release pipeline: the only place a platform is packaged for real.
const String _releasePath = '.github/workflows/release.yml';

/// The PR packaging dry runs (L0-L3).
const String _packagingWorkflowPath = '.github/workflows/packaging.yml';

/// The reusable gates release.yml calls.
const String _preflightPath = '.github/workflows/_preflight.yml';

const String _workflowsDir = '.github/workflows';
const String _setupFastforgeActionPath =
    '.github/actions/setup-fastforge/action.yml';

/// The Windows packaging retry loop, extracted from the workflow so it can be
/// asserted here (it used to be 34 lines of inline PowerShell).
const String _packageWindowsScriptPath = '.github/scripts/package-windows.ps1';

const String _pubspecPath = 'pubspec.yaml';

const String _windowsConfigPath = 'windows/packaging/exe/make_config.yaml';
const String _windowsTemplatePath = 'windows/packaging/exe/installer.iss';
const String _windowsLanguagesDir = 'windows/packaging/exe/languages';
const String _innoSetupScriptPath = '.github/scripts/ensure-inno-setup.ps1';
const String _appImageToolScriptPath =
    '.github/scripts/install-appimagetool.sh';

const String _debConfigPath = 'linux/packaging/deb/make_config.yaml';
const String _appImageConfigPath = 'linux/packaging/appimage/make_config.yaml';
const String _linuxCMakePath = 'linux/CMakeLists.txt';

const String _dmgConfigPath = 'macos/packaging/dmg/make_config.yaml';
const String _macAppInfoPath = 'macos/Runner/Configs/AppInfo.xcconfig';
const String _macInfoPlistPath = 'macos/Runner/Info.plist';
const String _xcodeProjectPath = 'macos/Runner.xcodeproj/project.pbxproj';
const String _ciPath = '.github/workflows/ci.yml';
const String _compileWorkflowPath = '.github/workflows/compile.yml';
const String _dryRunScriptPath =
    'tool/packaging/dry_run/bin/dry_run_packaging.dart';
const String _updateManifestToolPath = 'tool/update/lib/src/manifest.dart';
const String _macosVerifyScriptPath = '.github/scripts/verify-macos-arm64.sh';
const String _legacyMacosVerifyScriptPath =
    '.github/scripts/verify-macos-universal.sh';

/// Mustache template shared by release.yml and dry_run_packaging.dart so the
/// macOS artifact name carries the explicit `-arm64` suffix.
const String _macosArtifactTemplate =
    '{{name}}-{{build_name}}{{#has_build_number}}+{{build_number}}'
    '{{/has_build_number}}-{{platform}}-arm64.{{ext}}';

/// The dry run is its own package: flutter_app_packager pins archive ^3.6.1
/// while the app needs ^4.0.7, so they cannot share one resolution.
const String _dryRunPubspecPath = 'tool/packaging/dry_run/pubspec.yaml';
const String _dryRunLockPath = 'tool/packaging/dry_run/pubspec.lock';

const List<String> _platforms = <String>['linux', 'windows', 'macos'];

/// Makers that fastforge provides without a `make_config.yaml`.
const Set<String> _builtInTargets = <String>{'zip'};

/// Sections Inno Setup accepts. ISCC treats every line whose first non-blank
/// character is `[` as a section header, so this list doubles as the guard for
/// continuation lines that start with `[`.
const Set<String> _innoSections = <String>{
  'setup',
  'types',
  'components',
  'tasks',
  'dirs',
  'files',
  'icons',
  'ini',
  'installdelete',
  'languages',
  'messages',
  'custommessages',
  'registry',
  'run',
  'uninstallrun',
  'uninstalldelete',
  'code',
  'compiler',
};

/// The Liquid variables fastforge injects into the Inno Setup template
/// (`flutter_app_packager` 0.6.11, inno_setup_script.dart). A variable outside
/// this set renders to an empty string and silently drops a field.
const Set<String> _innoSetupLiquidVariables = <String>{
  'APP_ID',
  'APP_NAME',
  'APP_VERSION',
  'EXECUTABLE_NAME',
  'DISPLAY_NAME',
  'PUBLISHER_NAME',
  'PUBLISHER_URL',
  'CREATE_DESKTOP_ICON',
  'LAUNCH_AT_STARTUP',
  'INSTALL_DIR_NAME',
  'SOURCE_DIR',
  'OUTPUT_BASE_FILENAME',
  'LOCALES',
  'SETUP_ICON_FILE',
  'PRIVILEGES_REQUIRED',
  'ARCHITECTURES_ALLOWED',
  'ARCHITECTURES_INSTALL_IN_64BIT_MODE',
};

/// Language files that ship with Inno Setup itself (official translations).
const Set<String> _innoOfficialLanguages = <String>{
  'Default.isl',
  'Japanese.isl',
};

/// freedesktop.org menu categories: the main categories plus the additional
/// ones this app uses. Extend when a config adds a category.
const Set<String> _freedesktopCategories = <String>{
  'AudioVideo',
  'Audio',
  'Video',
  'Development',
  'Education',
  'Game',
  'Graphics',
  'Network',
  'Office',
  'Science',
  'Settings',
  'System',
  'Utility',
  'HamRadio',
};

enum ContractSeverity { error, warning }

class ContractIssue {
  const new(
    this.file,
    this.message, {
    this.line,
    this.severity = ContractSeverity.error,
  });

  final String file;
  final int? line;
  final String message;
  final ContractSeverity severity;

  /// GitHub Actions annotation: `::error file=...,line=...::message`.
  String toAnnotation() {
    final buffer = StringBuffer('::${severity.name} file=$file');
    if (line != null) buffer.write(',line=$line');
    buffer
      ..write(',title=Packaging contract')
      ..write('::')
      ..write(message.replaceAll('\n', ' '));
    return buffer.toString();
  }

  @override
  String toString() =>
      line == null ? '$file: $message' : '$file:$line: $message';
}

/// Read-only view of the files the contract checks need.
abstract class RepoView {
  String read(String path);
  bool exists(String path);
  bool isDirectory(String path);

  /// Basenames of the files directly inside [directory], sorted.
  List<String> listFiles(String directory);

  /// Basenames of the directories directly inside [directory], sorted.
  List<String> listDirectories(String directory);
}

/// [RepoView] backed by the working tree. Paths are resolved against the CWD,
/// so callers must run from the repository root.
class DiskRepo implements RepoView {
  const new();

  @override
  String read(String path) => File(path).readAsStringSync();

  @override
  bool exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

  @override
  bool isDirectory(String path) => FileSystemEntity.isDirectorySync(path);

  @override
  List<String> listFiles(String directory) {
    if (!isDirectory(directory)) return const <String>[];
    return Directory(directory)
        .listSync()
        .whereType<File>()
        .map((file) => p.basename(file.path))
        .toList()
      ..sort();
  }

  @override
  List<String> listDirectories(String directory) {
    if (!isDirectory(directory)) return const <String>[];
    return Directory(directory)
        .listSync()
        .whereType<Directory>()
        .map((dir) => p.basename(dir.path))
        .toList()
      ..sort();
  }
}

/// The activated fastforge, as read from the global pub cache.
class GlobalFastforge {
  const new({this.version, this.lock});

  factory read() {
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null) return const GlobalFastforge();
    final lockFile = File(
      p.join(home, '.pub-cache/global_packages/fastforge/pubspec.lock'),
    );
    final configFile = File(
      p.join(
        home,
        '.pub-cache/global_packages/fastforge/.dart_tool/package_config.json',
      ),
    );
    String? version;
    if (configFile.existsSync()) {
      version = _fastforgeVersionFromPackageConfig(
        configFile.readAsStringSync(),
      );
    }
    return GlobalFastforge(
      version: version,
      lock: lockFile.existsSync() ? lockFile.readAsStringSync() : null,
    );
  }

  /// Version from the global package config; null when it cannot be read.
  final String? version;

  /// Contents of the global `pubspec.lock`; null when it cannot be read.
  final String? lock;
}

String? _fastforgeVersionFromPackageConfig(String content) {
  try {
    final config = jsonDecode(content) as Map<String, dynamic>;
    final packages = (config['packages'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    for (final package in packages) {
      if (package['name'] != 'fastforge') continue;
      final rootUri = package['rootUri'] as String? ?? '';
      final match = RegExp(r'fastforge-(\d+\.\d+\.\d+)').firstMatch(rootUri);
      return match?.group(1);
    }
  } on FormatException {
    return null;
  }
  return null;
}

/// Runs every L0 check. Returns the issues found; an empty list means the
/// packaging configuration is consistent with the CI orchestration and the
/// pinned tools.
List<ContractIssue> validatePackagingContract(
  RepoView repo, {
  GlobalFastforge fastforge = const GlobalFastforge(),
}) {
  final issues = <ContractIssue>[];
  final pubspec = _readYaml(repo, _pubspecPath, issues);
  final release = _readFile(repo, _releasePath, issues);
  final windowsScript = _readFile(repo, _packageWindowsScriptPath, issues);
  final packaging = _readFile(repo, _packagingWorkflowPath, issues);
  final preflight = _readFile(repo, _preflightPath, issues);
  final ci = _readFile(repo, _ciPath, issues);
  final compile = _readFile(repo, _compileWorkflowPath, issues);

  final commands = _parsePackageCommands(release, windowsScript, issues);
  _checkTargetCoverage(repo, commands, issues);
  _checkPackagingOrchestration(
    packaging: packaging,
    ci: ci,
    release: release,
    issues: issues,
  );
  _checkReleaseOrchestration(
    release: release,
    preflight: preflight,
    windowsScript: windowsScript,
    issues: issues,
  );

  final exeConfig = _readYaml(repo, _windowsConfigPath, issues);
  if (exeConfig != null) {
    _checkWindows(repo, exeConfig, issues);
  }

  final debConfig = _readYaml(repo, _debConfigPath, issues);
  final appImageConfig = _readYaml(repo, _appImageConfigPath, issues);
  _checkLinux(repo, pubspec, debConfig, appImageConfig, issues);

  final dmgConfig = _readYaml(repo, _dmgConfigPath, issues);
  if (dmgConfig != null) {
    _checkMacos(repo, dmgConfig, compile, issues);
  }

  if (exeConfig != null && debConfig != null && appImageConfig != null) {
    _checkDisplayNameConsistency(exeConfig, debConfig, appImageConfig, issues);
  }

  _checkNoVersionLiterals(repo, pubspec, issues);
  _checkPackagerPin(repo, fastforge, issues);

  return issues;
}

// --- repository helpers ------------------------------------------------------

String? _readFile(RepoView repo, String path, List<ContractIssue> issues) {
  if (!repo.exists(path)) {
    issues.add(ContractIssue(path, 'file is missing'));
    return null;
  }
  return repo.read(path);
}

Map<String, dynamic>? _readYaml(
  RepoView repo,
  String path,
  List<ContractIssue> issues,
) {
  final content = _readFile(repo, path, issues);
  if (content == null) return null;
  return _parseYamlMap(path, content, issues);
}

Map<String, dynamic>? _parseYamlMap(
  String path,
  String content,
  List<ContractIssue> issues,
) {
  try {
    final value = jsonDecode(jsonEncode(loadYaml(content)));
    if (value is! Map<String, dynamic>) {
      issues.add(ContractIssue(path, 'expected a YAML mapping'));
      return null;
    }
    return value;
  } on YamlException catch (error) {
    issues.add(ContractIssue(path, 'invalid YAML: ${error.message}'));
    return null;
  } on FormatException catch (error) {
    issues.add(ContractIssue(path, 'invalid YAML: ${error.message}'));
    return null;
  }
}

String? _stringAt(Map<String, dynamic>? map, String key) {
  final value = map?[key];
  return value is String ? value : null;
}

// --- CI / packaging commands -------------------------------------------------

class _PackageCommand {
  const new(this.file, this.platform, this.targets);

  /// The file the invocation lives in.
  final String file;
  final String platform;
  final Set<String> targets;
}

/// Extracts every `fastforge:main package --platform=<p> --targets=<t>`
/// invocation from release.yml and the Windows packaging script.
///
/// This replaced the old `matrix='[...]'` parsing: that JSON blob was only ever
/// used as a boolean switch (`contains(..., '"platform":"linux"')`), while the
/// real targets were written a second time on each command line. Reading the
/// commands makes the executed targets the single source of truth.
List<_PackageCommand> _parsePackageCommands(
  String? release,
  String? windowsScript,
  List<ContractIssue> issues,
) {
  final commands = <_PackageCommand>[];
  final sources = <String, String?>{
    _releasePath: release,
    _packageWindowsScriptPath: windowsScript,
  };

  for (final entry in sources.entries) {
    final content = entry.value;
    if (content == null) continue;
    final starts = RegExp(r'fastforge:main\s+package')
        .allMatches(content)
        .map((match) => match.start)
        .toList();
    for (var i = 0; i < starts.length; i++) {
      final end = i + 1 < starts.length ? starts[i + 1] : content.length;
      final invocation = content.substring(starts[i], end);
      final platform = RegExp(r'--platform=(\w+)')
          .firstMatch(invocation)
          ?.group(1);
      final targets = RegExp(r'--targets=([\w,]+)')
          .firstMatch(invocation)
          ?.group(1);
      if (platform == null || targets == null) {
        issues.add(
          ContractIssue(
            entry.key,
            'cannot read the platform and targets of a fastforge package '
            'command; the target coverage check needs them on the command line',
            line: _lineOf(content, starts[i]),
          ),
        );
        continue;
      }
      commands.add(
        _PackageCommand(entry.key, platform, targets.split(',').toSet()),
      );
    }
  }

  if (commands.isEmpty) {
    issues.add(
      const ContractIssue(
        _releasePath,
        'no fastforge package command found; cannot check the release targets',
      ),
    );
  }
  return commands;
}

void _checkTargetCoverage(
  RepoView repo,
  List<_PackageCommand> commands,
  List<ContractIssue> issues,
) {
  final declared = <String>{};
  final packagedPlatforms = <String>{};
  for (final command in commands) {
    packagedPlatforms.add(command.platform);
    for (final target in command.targets) {
      declared.add('${command.platform}/$target');
      final configPath =
          '${command.platform}/packaging/$target/make_config.yaml';
      if (_builtInTargets.contains(target)) {
        if (repo.exists(configPath)) {
          issues.add(
            ContractIssue(
              configPath,
              '$target is a built-in fastforge maker and needs no configuration; '
              'this directory is dead weight',
              severity: ContractSeverity.warning,
            ),
          );
        }
        continue;
      }
      if (!repo.exists(configPath)) {
        issues.add(
          ContractIssue(
            configPath,
            '${command.file} packages $target for ${command.platform} but this '
            'config is missing',
          ),
        );
      }
    }
  }

  for (final platform in _platforms) {
    if (!packagedPlatforms.contains(platform)) {
      issues.add(
        ContractIssue(
          _releasePath,
          'no package command builds $platform; the release would ship an '
          'incomplete set',
        ),
      );
    }
  }

  // Reverse direction: a config nobody builds is a silent dead end.
  for (final platform in _platforms) {
    final packagingDir = '$platform/packaging';
    for (final target in repo.listDirectories(packagingDir)) {
      final configPath = '$packagingDir/$target/make_config.yaml';
      if (!repo.exists(configPath)) continue;
      if (!declared.contains('$platform/$target')) {
        issues.add(
          ContractIssue(
            configPath,
            'no release package command builds $platform/$target '
            '(orphan configuration)',
          ),
        );
      }
    }
  }
}

/// Checks packaging.yml: the reusable packaging verification called by ci.yml.
void _checkPackagingOrchestration({
  required String? packaging,
  required String? ci,
  required String? release,
  required List<ContractIssue> issues,
}) {
  if (packaging == null) return; // _readFile already reported the missing file.

  void requireJob(String job, String why) {
    if (!RegExp('^  $job:\\s*\$', multiLine: true).hasMatch(packaging)) {
      issues.add(
        ContractIssue(_packagingWorkflowPath, 'missing job "$job": $why'),
      );
    }
  }

  requireJob(
    'packaging-contract',
    'L0 must run for every code/unknown PR and queue candidate so a template '
        'error fails in seconds, not after a full build',
  );
  for (final platform in _platforms) {
    requireJob(
      'validate-packaging-$platform',
      'L1-L3 must compile the packaging config with the real tool before merge',
    );
  }
  requireJob(
    'report',
    'the reusable workflow must return a task-id -> result manifest to CI Gate',
  );

  // Validation and real packaging must not share an event. Once called from
  // ci.yml, packaging.yml must only be reachable through workflow_call; direct
  // PR/merge_group/push/dispatch triggers would duplicate or race the release
  // pipeline and bypass the unified execution plan.
  final triggers = _topLevelBlock(packaging, 'on');
  if (triggers == null) {
    issues.add(const ContractIssue(_packagingWorkflowPath, 'no on: block'));
  } else {
    if (!RegExp(r'^[ \t]*workflow_call:', multiLine: true).hasMatch(triggers)) {
      issues.add(
        const ContractIssue(
          _packagingWorkflowPath,
          'workflow_call is not a trigger; packaging.yml must be a reusable '
          'workflow called by ci.yml',
        ),
      );
    }
    for (final event in <String>[
      'pull_request',
      'merge_group',
      'workflow_dispatch',
      'push',
      'schedule',
    ]) {
      final pattern = RegExp('^[ \\t]*$event:', multiLine: true);
      if (pattern.hasMatch(triggers)) {
        final offset =
            packaging.indexOf(triggers) + pattern.firstMatch(triggers)!.start;
        issues.add(
          ContractIssue(
            _packagingWorkflowPath,
            '$event is registered as a direct trigger; packaging validation '
            'must only run through workflow_call so it cannot share an event '
            'with real packaging in release.yml',
            line: _lineOf(packaging, offset),
          ),
        );
      }
    }
  }

  if (ci != null && !ci.contains('uses: ./.github/workflows/packaging.yml')) {
    issues.add(
      const ContractIssue(
        _ciPath,
        'ci.yml does not call packaging.yml; packaging verification would not '
        'be part of the unified CI plan and CI Gate',
      ),
    );
  }
  if (release != null &&
      release.contains('uses: ./.github/workflows/packaging.yml')) {
    issues.add(
      const ContractIssue(
        _releasePath,
        'release.yml must not call packaging.yml; validation and real '
        'packaging must stay mutually exclusive',
      ),
    );
  }

  for (final platform in _platforms) {
    final job = 'validate-packaging-$platform';
    final block = _jobBlock(packaging, job);
    if (block == null) continue;
    if (block.contains('workflow_dispatch')) {
      final offset =
          packaging.indexOf(block) + block.indexOf('workflow_dispatch');
      issues.add(
        ContractIssue(
          _packagingWorkflowPath,
          '$job runs on workflow_dispatch; validation and packaging must not '
          'share an event',
          line: _lineOf(packaging, offset),
        ),
      );
    }
    if (block.contains("github.event_name == 'merge_group'") &&
        !block.contains('inputs.run_')) {
      issues.add(
        ContractIssue(
          _packagingWorkflowPath,
          '$job forces itself to run on merge_group instead of reading the '
          'plan input',
          line: _lineOf(packaging, packaging.indexOf(block)),
        ),
      );
    }
  }

  final report = _jobBlock(packaging, 'report');
  if (report != null) {
    if (!RegExp(r'if:\s*always\(\)', multiLine: true).hasMatch(report)) {
      issues.add(
        const ContractIssue(
          _packagingWorkflowPath,
          'report must run with if: always() so failed or skipped tasks are '
          'still reported to CI Gate',
        ),
      );
    }
    if (!report.contains('outputs:') ||
        !report.contains(r'results: ${{ steps.collect.outputs.results }}')) {
      issues.add(
        const ContractIssue(
          _packagingWorkflowPath,
          'report must expose a results output from steps.collect.outputs.results',
        ),
      );
    }
    for (final taskJob in <String>[
      'packaging-contract',
      ..._platforms.map((platform) => 'validate-packaging-$platform'),
    ]) {
      if (!report.contains(taskJob)) {
        issues.add(
          ContractIssue(
            _packagingWorkflowPath,
            'report does not cover task job "$taskJob" in its manifest',
          ),
        );
      }
    }
  }

  if (packaging.contains('dorny/paths-filter')) {
    issues.add(
      const ContractIssue(
        _packagingWorkflowPath,
        'packaging.yml contains a local path filter; use the shared '
        '.github/ci/change-filters.yml plan instead',
      ),
    );
  }

  // The compiler layout and the appimagetool pin exist once, not per job.
  for (final script in <String>[
    _innoSetupScriptPath,
    _appImageToolScriptPath,
  ]) {
    if (!packaging.contains(script)) {
      issues.add(
        ContractIssue(
          _packagingWorkflowPath,
          'packaging.yml does not call $script; the duplicated step would drift',
        ),
      );
    }
  }
}

/// Checks release.yml and the gates it calls in _preflight.yml.
void _checkReleaseOrchestration({
  required String? release,
  required String? preflight,
  required String? windowsScript,
  required List<ContractIssue> issues,
}) {
  if (release != null) {
    if (!release.contains('uses: ./.github/workflows/_preflight.yml')) {
      issues.add(
        const ContractIssue(
          _releasePath,
          'release.yml does not call _preflight.yml; the three gates would have '
          'to be wired into every package job by hand',
        ),
      );
    }

    final triggers = _topLevelBlock(release, 'on');
    if (triggers == null) {
      issues.add(const ContractIssue(_releasePath, 'no on: block'));
    } else {
      if (!RegExp(r"tags:\s*\['v\*'\]").hasMatch(triggers)) {
        issues.add(
          const ContractIssue(
            _releasePath,
            'a v* tag push is not a trigger; the release would never run',
          ),
        );
      }
      if (!RegExp(
        r'^\s*workflow_dispatch:',
        multiLine: true,
      ).hasMatch(triggers)) {
        issues.add(
          const ContractIssue(
            _releasePath,
            'workflow_dispatch is not a trigger; a release pipeline could not be '
            'rehearsed per platform',
          ),
        );
      }
    }

    for (final platform in _platforms) {
      final block = _jobBlock(release, 'package-$platform');
      if (block == null) {
        issues.add(
          ContractIssue(_releasePath, 'missing job "package-$platform"'),
        );
        continue;
      }
      if (!block.contains('needs: preflight')) {
        issues.add(
          ContractIssue(
            _releasePath,
            'package-$platform does not wait for the preflight gates; a template '
            'error would be found only after the bundle is built',
          ),
        );
      }
      if (!block.contains('runs-on:')) {
        issues.add(
          ContractIssue(_releasePath, 'package-$platform has no runs-on'),
        );
      } else if (platform == 'linux' &&
          !RegExp(
            r'^\s*runs-on:\s*ubuntu-22\.04\s*$',
            multiLine: true,
          ).hasMatch(block)) {
        issues.add(
          const ContractIssue(
            _releasePath,
            'package-linux must pin ubuntu-22.04: a newer runner would silently '
            'raise the glibc floor promised by the release (issue #23)',
          ),
        );
      }
    }

    for (final script in <String>[
      _innoSetupScriptPath,
      _appImageToolScriptPath,
      _packageWindowsScriptPath,
    ]) {
      if (!release.contains(script)) {
        issues.add(
          ContractIssue(
            _releasePath,
            'release.yml does not call $script; the duplicated step would drift',
          ),
        );
      }
    }
  }

  if (preflight != null) {
    final block = _jobBlock(preflight, 'packaging-contract');
    if (block == null) {
      issues.add(
        const ContractIssue(_preflightPath, 'missing job "packaging-contract"'),
      );
    } else if (!block.contains('./.github/actions/run-packaging-contract')) {
      issues.add(
        const ContractIssue(
          _preflightPath,
          'the packaging-contract job does not use '
          '.github/actions/run-packaging-contract, so it can drift from the PR gate',
        ),
      );
    }
  }

  if (windowsScript != null) {
    // A template error must short-circuit the retry loop instead of rebuilding
    // the bundle three times (~9m30s in run 43702798064). The markers are
    // compared as single-quoted PowerShell literals, so the explanatory comment
    // above the pattern list cannot satisfy the check.
    for (final marker in <String>[
      'Invalid section tag',
      'Compile aborted',
      r'error C\d{4}:',
    ]) {
      if (!windowsScript.contains("'$marker'")) {
        issues.add(
          ContractIssue(
            _packageWindowsScriptPath,
            "the package retry loop does not treat '$marker' as deterministic; "
            'that failure would rebuild the app three times',
          ),
        );
      }
    }
  }
}

/// The text of a job block in a workflow (from `  name:` to the next job).
String? _jobBlock(String content, String job) {
  final match = RegExp('^  $job:\\s*\$', multiLine: true).firstMatch(content);
  if (match == null) return null;
  final start = match.end;
  final next = RegExp(
    r'^  \S[^\n]*:\s*$',
    multiLine: true,
  ).firstMatch(content.substring(start));
  return next == null
      ? content.substring(start)
      : content.substring(start, start + next.start);
}

/// The text of a top-level key block (from `key:` in column 0 to the next key
/// in column 0). Used to look at the `on:` trigger list in isolation, so a job
/// that merely mentions an event name cannot satisfy a trigger check.
String? _topLevelBlock(String content, String key) {
  final header = RegExp('^$key:[ \\t]*\$', multiLine: true).firstMatch(content);
  if (header == null) return null;
  final rest = content.substring(header.end);
  final next = RegExp(r'^[^\s#]', multiLine: true).firstMatch(rest);
  return next == null ? rest : rest.substring(0, next.start);
}

// --- Windows ----------------------------------------------------------------

void _checkWindows(
  RepoView repo,
  Map<String, dynamic> config,
  List<ContractIssue> issues,
) {
  final template = _readFile(repo, _windowsTemplatePath, issues);
  final appId = _stringAt(config, 'app_id');
  if (appId == null) {
    issues.add(const ContractIssue(_windowsConfigPath, 'app_id is missing'));
  } else if (!RegExp(
    r'^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$',
  ).hasMatch(appId)) {
    issues.add(
      ContractIssue(
        _windowsConfigPath,
        'app_id "$appId" is not a GUID without braces; Inno Setup parses braces '
        'as constants and the AppId is the upgrade identity',
      ),
    );
  }

  final privileges = _stringAt(config, 'privileges_required');
  if (privileges != null &&
      !const <String>{'lowest', 'admin', 'none'}.contains(privileges)) {
    issues.add(
      ContractIssue(
        _windowsConfigPath,
        'privileges_required "$privileges" is not one of lowest / admin / none',
      ),
    );
  }

  final installDir = _stringAt(config, 'install_dir_name');
  if (installDir != null && !installDir.startsWith('{')) {
    issues.add(
      ContractIssue(
        _windowsConfigPath,
        'install_dir_name "$installDir" does not start with an Inno Setup constant',
      ),
    );
  }

  final scriptTemplate = _stringAt(config, 'script_template');
  if (scriptTemplate == null) {
    issues.add(
      const ContractIssue(_windowsConfigPath, 'script_template is missing'),
    );
  } else {
    final templatePath = 'windows/packaging/exe/$scriptTemplate';
    if (!repo.exists(templatePath)) {
      issues.add(
        ContractIssue(
          _windowsConfigPath,
          'script_template "$scriptTemplate" does not exist',
        ),
      );
    }
  }

  final icon = _stringAt(config, 'setup_icon_file');
  if (icon == null) {
    issues.add(
      const ContractIssue(_windowsConfigPath, 'setup_icon_file is missing'),
    );
  } else {
    if (!repo.exists(icon)) {
      issues.add(
        ContractIssue(
          _windowsConfigPath,
          'setup_icon_file "$icon" does not exist',
        ),
      );
    } else if (!icon.toLowerCase().endsWith('.ico')) {
      issues.add(
        ContractIssue(
          _windowsConfigPath,
          'setup_icon_file "$icon" is not a .ico',
        ),
      );
    }
    final iconDir = p.dirname(icon);
    for (final size in <int>[58, 116, 174]) {
      final path = p.posix.join(iconDir, 'wizard_small_image_$size.png');
      if (!repo.exists(path)) {
        issues.add(
          ContractIssue(
            path,
            'missing wizard image; the template derives it from setup_icon_file at compile time',
          ),
        );
      }
    }
  }

  if (template == null) return;
  _checkInnoSectionTags(template, issues);
  _checkInnoLiquid(template, issues);
  _checkInnoLanguages(repo, template, issues);
  _checkInnoCustomMessages(template, issues);
  _checkInnoInstallDelete(template, issues);
  _checkInnoMinVersion(repo, template, issues);
}

/// ISCC splits sections line by line: any line whose first non-blank character
/// is `[` starts a section. A wrapped statement must therefore never put `[` at
/// the start of a continuation line (run 43702798064).
void _checkInnoSectionTags(String template, List<ContractIssue> issues) {
  final lines = template.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final match = RegExp(r'^\s*\[([^\]]*)').firstMatch(lines[i]);
    if (match == null) continue;
    final tag = match.group(1)!.trim();
    if (_innoSections.contains(tag.toLowerCase())) continue;
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'Invalid section tag "[$tag": ISCC treats a line whose first non-blank '
        'character is "[" as a section header, so a continuation line must not '
        'start with "["',
        line: i + 1,
      ),
    );
  }
}

void _checkInnoLiquid(String template, List<ContractIssue> issues) {
  for (final match in RegExp(
    r'\{\{\s*([A-Za-z0-9_]+)\s*\}\}',
  ).allMatches(template)) {
    final variable = match.group(1)!;
    if (_innoSetupLiquidVariables.contains(variable)) continue;
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'unknown Liquid variable {{$variable}}: fastforge injects only '
        '${_innoSetupLiquidVariables.length} variables, so it renders to an empty string',
        line: _lineOf(template, match.start),
      ),
    );
  }
  for (final match in RegExp(
    r'\{%\s*(?:if|unless|elsif)\s+([A-Za-z0-9_]+)',
  ).allMatches(template)) {
    final variable = match.group(1)!;
    if (_innoSetupLiquidVariables.contains(variable)) continue;
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'unknown Liquid variable "$variable" in a {% if %} tag',
        line: _lineOf(template, match.start),
      ),
    );
  }
  for (final match in RegExp(
    r'\{%\s*(?:for|assign)\s+[A-Za-z0-9_]*\s*(?:in|=)\s*([A-Za-z0-9_]+)',
  ).allMatches(template)) {
    final variable = match.group(1)!;
    if (_innoSetupLiquidVariables.contains(variable)) continue;
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'unknown Liquid variable "$variable" in a loop/assignment',
        line: _lineOf(template, match.start),
      ),
    );
  }

  final ifCount = RegExp(r'\{%\s*if\b').allMatches(template).length;
  final endifCount = RegExp(r'\{%\s*endif\s*%\}').allMatches(template).length;
  if (ifCount != endifCount) {
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'unbalanced Liquid conditionals: $ifCount {% if %} vs $endifCount {% endif %}',
      ),
    );
  }

  final code = _sectionBody(template, 'code');
  if (code != null) {
    for (var i = 0; i < code.lines.length; i++) {
      if (code.lines[i].contains('{{') || code.lines[i].contains('{%')) {
        issues.add(
          ContractIssue(
            _windowsTemplatePath,
            '[Code] contains a Liquid delimiter; the file is rendered by Liquid '
            'before ISCC runs, so it would silently change the upgrade logic',
            line: code.headerLine + 1 + i,
          ),
        );
      }
    }
  }
}

void _checkInnoLanguages(
  RepoView repo,
  String template,
  List<ContractIssue> issues,
) {
  final section = _sectionBody(template, 'languages');
  if (section == null) {
    issues.add(
      const ContractIssue(_windowsTemplatePath, 'no [Languages] section'),
    );
    return;
  }
  final files = RegExp(r'MessagesFile:\s*"([^"]+)"')
      .allMatches(section.lines.join('\n'))
      .map((m) => m.group(1)!.replaceAll(r'\', '/'))
      .toList();
  if (files.length != 4) {
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        '[Languages] must list the four shipped languages, found ${files.length}',
        line: section.headerLine,
      ),
    );
  }
  for (final expected in <String>[
    'compiler:Default.isl',
    'compiler:Languages/ChineseSimplified.isl',
    'compiler:Languages/ChineseTraditional.isl',
    'compiler:Languages/Japanese.isl',
  ]) {
    if (!files.contains(expected)) {
      issues.add(
        ContractIssue(
          _windowsTemplatePath,
          '[Languages] is missing $expected; a dropped language file makes the '
          'installer fall back to English',
          line: section.headerLine,
        ),
      );
    }
  }

  // The vendored unofficial translations must match both the template and the
  // copy step in ensure-inno-setup.ps1: Inno Setup ships no Chinese .isl, so a
  // file that is not copied into the compiler's Languages\ directory fails at
  // compile time.
  final referenced = files
      .map(_languageFileName)
      .where((file) => !_innoOfficialLanguages.contains(file))
      .toSet();
  final vendored = repo.listFiles(_windowsLanguagesDir).toSet();
  if (referenced.length != vendored.length ||
      !referenced.containsAll(vendored)) {
    issues.add(
      ContractIssue(
        _windowsLanguagesDir,
        'vendored language files $vendored do not match the unofficial files '
        'referenced by [Languages] $referenced',
      ),
    );
  }

  final setupScript = _readFile(repo, _innoSetupScriptPath, issues);
  if (setupScript == null) return;
  final copyBlock = RegExp(r'foreach \(\$name in @\(([\s\S]*?)\)\)')
      .firstMatch(setupScript);
  if (copyBlock == null) {
    issues.add(
      const ContractIssue(
        _innoSetupScriptPath,
        r'cannot locate the vendored language copy list (foreach $name in @(...))',
      ),
    );
  } else {
    final copied = RegExp(r"'([^']+\.isl)'")
        .allMatches(copyBlock.group(1)!)
        .map((m) => m.group(1)!)
        .toSet();
    if (copied.length != vendored.length || !copied.containsAll(vendored)) {
      issues.add(
        ContractIssue(
          _innoSetupScriptPath,
          'the Inno Setup copy step copies $copied but $vendored is vendored; '
          'the installer would fail to find a language file at compile time',
        ),
      );
    }
  }
}

/// `compiler:Languages\ChineseSimplified.isl` -> `ChineseSimplified.isl`.
String _languageFileName(String messagesFile) {
  final withoutPrefix = messagesFile.replaceFirst('compiler:', '');
  return p.posix.basename(withoutPrefix.replaceAll(r'\', '/'));
}

void _checkInnoCustomMessages(String template, List<ContractIssue> issues) {
  final languagesSection = _sectionBody(template, 'languages');
  if (languagesSection == null) return;
  final languages = RegExp(r'Name:\s*"([^"]+)"')
      .allMatches(languagesSection.lines.join('\n'))
      .map((m) => m.group(1)!)
      .toList();
  final messages = _sectionBody(template, 'custommessages');
  if (messages == null) {
    issues.add(
      const ContractIssue(_windowsTemplatePath, 'no [CustomMessages] section'),
    );
    return;
  }

  final keys = <String>{};
  final present = <String>{};
  for (var i = 0; i < messages.lines.length; i++) {
    final match = RegExp(r'^\s*([A-Za-z]+)\.([A-Za-z0-9_]+)\s*=')
        .firstMatch(messages.lines[i]);
    if (match == null) continue;
    keys.add(match.group(2)!);
    present.add('${match.group(1)}.${match.group(2)}');
  }
  if (keys.isEmpty) {
    issues.add(
      const ContractIssue(
        _windowsTemplatePath,
        '[CustomMessages] has no entries',
      ),
    );
    return;
  }
  for (final key in keys) {
    for (final language in languages) {
      if (!present.contains('$language.$key')) {
        issues.add(
          ContractIssue(
            _windowsTemplatePath,
            '[CustomMessages] key "$key" has no "$language" translation; the '
            'wizard would show the key name',
            line: messages.headerLine,
          ),
        );
      }
    }
  }

  final code = _sectionBody(template, 'code');
  if (code != null) {
    for (var i = 0; i < code.lines.length; i++) {
      for (final match in RegExp(
        r"CustomMessage\(\s*'([^']+)'\s*\)",
      ).allMatches(code.lines[i])) {
        if (keys.contains(match.group(1))) continue;
        issues.add(
          ContractIssue(
            _windowsTemplatePath,
            "CustomMessage('${match.group(1)}') is not defined in [CustomMessages]",
            line: code.headerLine + 1 + i,
          ),
        );
      }
    }
  }
}

void _checkInnoInstallDelete(String template, List<ContractIssue> issues) {
  final section = _sectionBody(template, 'installdelete');
  if (section == null) {
    issues.add(
      const ContractIssue(_windowsTemplatePath, 'no [InstallDelete] section'),
    );
    return;
  }
  final names = RegExp(r'Name:\s*"([^"]+)"')
      .allMatches(section.lines.join('\n'))
      .map((m) => m.group(1)!)
      .toList();
  if (names.isEmpty) {
    issues.add(
      const ContractIssue(
        _windowsTemplatePath,
        '[InstallDelete] has no Name entries',
      ),
    );
    return;
  }
  for (final name in names) {
    final normalized = name.replaceAll(RegExp(r'\\+$'), '');
    if (normalized == r'{app}\*' || normalized == '{app}') {
      issues.add(
        ContractIssue(
          _windowsTemplatePath,
          '[InstallDelete] deletes the whole install directory ($name)',
          line: section.headerLine,
        ),
      );
      continue;
    }
    if (RegExp(r'\\(db|log)(\\|$)').hasMatch(normalized)) {
      issues.add(
        ContractIssue(
          _windowsTemplatePath,
          '[InstallDelete] touches user data ($name); lib/common/dirs.dart can fall '
          'back to writing under the install directory',
          line: section.headerLine,
        ),
      );
    }
  }
}

void _checkInnoMinVersion(
  RepoView repo,
  String template,
  List<ContractIssue> issues,
) {
  final setup = _sectionBody(template, 'setup');
  if (setup == null) {
    issues.add(const ContractIssue(_windowsTemplatePath, 'no [Setup] section'));
    return;
  }
  final match = RegExp(
    r'^\s*MinVersion\s*=\s*(\S+)\s*$',
    multiLine: true,
  ).firstMatch(setup.lines.join('\n'));
  if (match == null) {
    issues.add(
      const ContractIssue(_windowsTemplatePath, '[Setup] has no MinVersion'),
    );
    return;
  }
  final floor = match.group(1)!;
  final buildMatch = RegExp(r'^10\.0\.(\d+)$').firstMatch(floor);
  if (buildMatch == null) {
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'MinVersion "$floor" is not of the form 10.0.<build>',
        line: setup.headerLine,
      ),
    );
    return;
  }
  final build = buildMatch.group(1)!;
  const runner = 'windows/runner/main.cpp';
  if (!repo.exists(runner)) {
    issues.add(const ContractIssue(runner, 'file is missing'));
    return;
  }
  if (!repo.read(runner).contains(build)) {
    issues.add(
      ContractIssue(
        _windowsTemplatePath,
        'MinVersion build $build does not match the runtime floor enforced by $runner',
        line: setup.headerLine,
      ),
    );
  }
}

// --- macOS ------------------------------------------------------------------

void _checkMacos(
  RepoView repo,
  Map<String, dynamic> config,
  String? compile,
  List<ContractIssue> issues,
) {
  _checkMacosArchitecture(repo, issues);
  _checkMacosArtifactNaming(repo, issues);
  _checkMacosVerifyScript(repo, compile, issues);

  final title = _stringAt(config, 'title');
  if (title == null || title.trim().isEmpty) {
    issues.add(const ContractIssue(_dmgConfigPath, 'title is missing'));
  }

  final contents = config['contents'];
  if (contents is! List || contents.isEmpty) {
    issues.add(
      const ContractIssue(_dmgConfigPath, 'contents must be a non-empty list'),
    );
    return;
  }

  final productName = _readProductName(repo, issues);
  var fileCount = 0;
  var applicationsLink = 0;
  final window = config['window'];
  num? windowWidth;
  num? windowHeight;
  if (window is Map<String, dynamic>) {
    final size = window['size'];
    if (size is Map<String, dynamic>) {
      windowWidth = size['width'] as num?;
      windowHeight = size['height'] as num?;
    }
  }

  for (var i = 0; i < contents.length; i++) {
    final item = contents[i];
    if (item is! Map<String, dynamic>) {
      issues.add(
        ContractIssue(_dmgConfigPath, 'contents[$i] is not a mapping'),
      );
      continue;
    }
    final type = item['type'];
    final path = item['path'];
    if (type is! String ||
        !const <String>{'file', 'link', 'position'}.contains(type)) {
      issues.add(
        ContractIssue(
          _dmgConfigPath,
          'contents[$i].type "$type" is not file / link / position',
        ),
      );
    }
    if (item['x'] is! num || item['y'] is! num) {
      issues.add(
        ContractIssue(_dmgConfigPath, 'contents[$i] needs numeric x and y'),
      );
    }
    if (path is! String) {
      issues.add(ContractIssue(_dmgConfigPath, 'contents[$i].path is missing'));
      continue;
    }
    if (type == 'file') {
      fileCount++;
      if (productName != null) {
        final basename = p.posix.basename(path);
        if (basename != '$productName.app') {
          issues.add(
            ContractIssue(
              _dmgConfigPath,
              'contents[$i].path "$path" does not match PRODUCT_NAME "$productName" '
              'from $_macAppInfoPath (expected "$productName.app")',
            ),
          );
        }
      }
    }
    if (type == 'link' && path == '/Applications') applicationsLink++;
    if (windowWidth != null &&
        windowHeight != null &&
        item['x'] is num &&
        item['y'] is num) {
      final x = item['x'] as num;
      final y = item['y'] as num;
      if (x < 0 || y < 0 || x > windowWidth || y > windowHeight) {
        issues.add(
          ContractIssue(
            _dmgConfigPath,
            'contents[$i] at ($x, $y) falls outside the '
            '${windowWidth.toInt()}x${windowHeight.toInt()} window',
          ),
        );
      }
    }
  }
  if (fileCount != 1) {
    issues.add(
      ContractIssue(
        _dmgConfigPath,
        'expected exactly one type: file item, found $fileCount',
      ),
    );
  }
  if (applicationsLink != 1) {
    issues.add(
      ContractIssue(
        _dmgConfigPath,
        'expected exactly one link to /Applications, found $applicationsLink',
      ),
    );
  }

  final infoPlist = _readFile(repo, _macInfoPlistPath, issues);
  if (infoPlist == null) return;
  for (final key in <String>['CFBundleShortVersionString', 'CFBundleVersion']) {
    final expected = key == 'CFBundleShortVersionString'
        ? r'$(FLUTTER_BUILD_NAME)'
        : r'$(FLUTTER_BUILD_NUMBER)';
    final value = RegExp('<key>$key</key>\\s*<string>([^<]*)</string>')
        .firstMatch(infoPlist)
        ?.group(1)
        ?.trim();
    if (value == null) {
      issues.add(ContractIssue(_macInfoPlistPath, '$key is missing'));
    } else if (value != expected) {
      issues.add(
        ContractIssue(
          _macInfoPlistPath,
          '$key is "$value" but must be "$expected"; a literal version drifts from pubspec.yaml',
        ),
      );
    }
  }
}

String? _readProductName(RepoView repo, List<ContractIssue> issues) {
  final content = _readFile(repo, _macAppInfoPath, issues);
  if (content == null) return null;
  final match = RegExp(
    r'^\s*PRODUCT_NAME\s*=\s*(.*)$',
    multiLine: true,
  ).firstMatch(content);
  if (match == null) {
    issues.add(const ContractIssue(_macAppInfoPath, 'PRODUCT_NAME is missing'));
    return null;
  }
  return match.group(1)!.trim();
}

/// Every project-level Xcode build configuration must lock macOS to arm64.
void _checkMacosArchitecture(RepoView repo, List<ContractIssue> issues) {
  final content = _readFile(repo, _xcodeProjectPath, issues);
  if (content == null) return;
  final blocks = RegExp(
    r'([0-9A-F]{24}) /\* (\w+) \*/ = \{\s*\n\s*isa = XCBuildConfiguration;'
    r'([\s\S]*?)\n\t\t\};',
  ).allMatches(content);
  final seen = <String>{};
  for (final block in blocks) {
    final name = block.group(2)!;
    final body = block.group(3)!;
    // Target-level configurations inherit these settings; only the project-level
    // blocks carry SDKROOT.
    if (!body.contains('SDKROOT = macosx;')) continue;
    seen.add(name);
    final line = _lineOf(content, block.start);
    for (final setting in <String>[
      'ARCHS = arm64;',
      'EXCLUDED_ARCHS = x86_64;',
    ]) {
      if (!body.contains(setting)) {
        issues.add(
          ContractIssue(
            _xcodeProjectPath,
            'the project-level $name configuration is missing "$setting"; '
            'macOS builds must stay arm64-only',
            line: line,
          ),
        );
      }
    }
  }
  for (final name in <String>['Debug', 'Profile', 'Release']) {
    if (!seen.contains(name)) {
      issues.add(
        ContractIssue(
          _xcodeProjectPath,
          'no project-level $name configuration found; cannot verify the arm64 '
          'lock',
        ),
      );
    }
  }
}

/// The `-macos-arm64.dmg` name has to agree across release.yml, the dry run and
/// the update manifest tool.
void _checkMacosArtifactNaming(RepoView repo, List<ContractIssue> issues) {
  final release = _readFile(repo, _releasePath, issues);
  if (release != null) {
    final block = _jobBlock(release, 'package-macos');
    if (block == null) {
      issues.add(
        const ContractIssue(_releasePath, 'missing job "package-macos"'),
      );
    } else if (!block.contains('--artifact-name=')) {
      issues.add(
        const ContractIssue(
          _releasePath,
          'package-macos does not pass --artifact-name; the macOS asset would '
          'fall back to a name without -arm64',
        ),
      );
    } else if (!block.contains('-{{platform}}-arm64.{{ext}}')) {
      issues.add(
        const ContractIssue(
          _releasePath,
          'package-macos --artifact-name does not contain the -arm64 template',
        ),
      );
    }
  }

  final dryRun = _readFile(repo, _dryRunScriptPath, issues);
  if (dryRun != null &&
      (!dryRun.contains('artifact_name') ||
          !dryRun.contains(_macosArtifactTemplate))) {
    issues.add(
      const ContractIssue(
        _dryRunScriptPath,
        'the dry run does not use the -macos-arm64.dmg naming template; it must '
        'match release.yml',
      ),
    );
  }

  final manifest = _readFile(repo, _updateManifestToolPath, issues);
  if (manifest != null &&
      (!manifest.contains("suffix: '-macos-arm64.dmg'") ||
          !manifest.contains("arch: 'arm64'"))) {
    issues.add(
      const ContractIssue(
        _updateManifestToolPath,
        'the update manifest tool does not publish the macOS asset as '
        "arch 'arm64' with suffix '-macos-arm64.dmg'",
      ),
    );
  }
}

/// Both CI workflows must run the arm64-only verifier, and the legacy universal
/// verifier must be gone.
void _checkMacosVerifyScript(
  RepoView repo,
  String? compile,
  List<ContractIssue> issues,
) {
  final contents = <String, String?>{
    _releasePath: _readFile(repo, _releasePath, issues),
    _compileWorkflowPath: compile,
  };
  for (final entry in contents.entries) {
    final content = entry.value;
    if (content == null) continue;
    if (!content.contains(_macosVerifyScriptPath)) {
      issues.add(
        ContractIssue(
          entry.key,
          'does not run $_macosVerifyScriptPath; the arm64-only slices would '
          'not be verified in CI',
        ),
      );
    }
  }
  if (!repo.exists(_macosVerifyScriptPath)) {
    issues.add(
      const ContractIssue(
        _macosVerifyScriptPath,
        'file is missing; the arm64-only slice check would not run',
      ),
    );
  }
  if (repo.exists(_legacyMacosVerifyScriptPath)) {
    issues.add(
      const ContractIssue(
        _legacyMacosVerifyScriptPath,
        'legacy universal verification script is still present; remove it so '
        'nothing keeps asserting x86_64 slices',
      ),
    );
  }
}

// --- Linux ------------------------------------------------------------------

void _checkLinux(
  RepoView repo,
  Map<String, dynamic>? pubspec,
  Map<String, dynamic>? deb,
  Map<String, dynamic>? appImage,
  List<ContractIssue> issues,
) {
  if (deb != null) _checkDebConfig(repo, deb, issues);
  if (appImage != null) _checkAppImageConfig(repo, appImage, issues);

  final cmake = _readFile(repo, _linuxCMakePath, issues);
  final appName = _stringAt(pubspec, 'name');
  if (cmake != null) {
    final binary = RegExp(r'set\(BINARY_NAME\s+"([^"]+)"\)')
        .firstMatch(cmake)
        ?.group(1);
    if (binary == null) {
      issues.add(
        const ContractIssue(
          _linuxCMakePath,
          'set(BINARY_NAME "...") is missing',
        ),
      );
    } else if (appName != null && binary != appName) {
      issues.add(
        ContractIssue(
          _linuxCMakePath,
          'BINARY_NAME "$binary" differs from the package name "$appName"; the deb '
          'desktop file, /usr/bin symlink and install path are derived from it',
        ),
      );
    }
  }
}

void _checkDebConfig(
  RepoView repo,
  Map<String, dynamic> deb,
  List<ContractIssue> issues,
) {
  final packageName = _stringAt(deb, 'package_name');
  if (packageName == null || packageName.isEmpty) {
    issues.add(const ContractIssue(_debConfigPath, 'package_name is required'));
  } else if (!RegExp(r'^[a-z0-9][a-z0-9+.-]*$').hasMatch(packageName)) {
    issues.add(
      ContractIssue(
        _debConfigPath,
        'package_name "$packageName" is outside the Debian policy character set '
        '(lowercase letters, digits, + . -)',
      ),
    );
  }

  final maintainer = deb['maintainer'];
  if (maintainer is! Map<String, dynamic>) {
    issues.add(const ContractIssue(_debConfigPath, 'maintainer is required'));
  } else {
    for (final field in <String>['name', 'email']) {
      final value = maintainer[field];
      if (value is! String || value.trim().isEmpty) {
        issues.add(
          ContractIssue(_debConfigPath, 'maintainer.$field is required'),
        );
      }
    }
  }

  final installedSize = deb['installed_size'];
  if (installedSize is! int || installedSize <= 0) {
    issues.add(
      const ContractIssue(
        _debConfigPath,
        'installed_size must be a positive integer',
      ),
    );
  }

  final dependencies = deb['dependencies'];
  if (dependencies is! List || dependencies.isEmpty) {
    issues.add(
      const ContractIssue(
        _debConfigPath,
        'dependencies must be a non-empty list',
      ),
    );
  } else {
    final normalized = <String>[];
    for (final dependency in dependencies) {
      if (dependency is! String) {
        issues.add(
          ContractIssue(
            _debConfigPath,
            'dependency "$dependency" is not a string',
          ),
        );
        continue;
      }
      final compact = dependency.replaceAll(RegExp(r'\s+'), ' ');
      normalized.add(compact);
      if (!RegExp(
        r'^[a-z0-9][a-z0-9+.-]*(\s*\((<<|<=|=|>=|>>)\s*[0-9A-Za-z.+~:-]+\))?$',
      ).hasMatch(compact)) {
        issues.add(
          ContractIssue(
            _debConfigPath,
            'dependency "$dependency" is not "name" or "name (>= version)"',
          ),
        );
      }
    }
    if (!normalized.contains('libc6 (>= 2.35)')) {
      issues.add(
        const ContractIssue(
          _debConfigPath,
          'libc6 (>= 2.35) is missing; the floor is Ubuntu 22.04 / Debian 12 (issue #23)',
        ),
      );
    }
  }

  _checkIconAndCategories(repo, deb, _debConfigPath, issues);
}

void _checkAppImageConfig(
  RepoView repo,
  Map<String, dynamic> config,
  List<ContractIssue> issues,
) {
  final displayName = _stringAt(config, 'display_name');
  if (displayName == null || displayName.trim().isEmpty) {
    issues.add(
      const ContractIssue(_appImageConfigPath, 'display_name is required'),
    );
  }
  _checkIconAndCategories(repo, config, _appImageConfigPath, issues);
}

void _checkIconAndCategories(
  RepoView repo,
  Map<String, dynamic> config,
  String path,
  List<ContractIssue> issues,
) {
  final icon = _stringAt(config, 'icon');
  if (icon == null || icon.isEmpty) {
    issues.add(ContractIssue(path, 'icon is required'));
  } else if (!repo.exists(icon)) {
    issues.add(ContractIssue(path, 'icon "$icon" does not exist'));
  } else if (!icon.toLowerCase().endsWith('.png')) {
    issues.add(ContractIssue(path, 'icon "$icon" is not a PNG'));
  }

  final genericName = _stringAt(config, 'generic_name');
  if (genericName == null || genericName.trim().isEmpty) {
    issues.add(ContractIssue(path, 'generic_name is required'));
  }

  final keywords = config['keywords'];
  if (keywords is! List || keywords.isEmpty) {
    issues.add(ContractIssue(path, 'keywords must be a non-empty list'));
  }

  final categories = config['categories'];
  if (categories is! List || categories.isEmpty) {
    issues.add(ContractIssue(path, 'categories must be a non-empty list'));
    return;
  }
  for (final category in categories) {
    if (category is! String || !_freedesktopCategories.contains(category)) {
      issues.add(
        ContractIssue(
          path,
          'category "$category" is not a freedesktop menu category',
        ),
      );
    }
  }
  // freedesktop.org: Audio and Video are sub-categories, so they require the
  // main AudioVideo category. appimagetool warns about this today and says the
  // warning becomes fatal in the future; dpkg-deb does not check it at all.
  final present = categories.whereType<String>().toSet();
  if ((present.contains('Audio') || present.contains('Video')) &&
      !present.contains('AudioVideo')) {
    issues.add(
      ContractIssue(
        path,
        'categories contain Audio/Video without AudioVideo; freedesktop.org '
        'requires the main AudioVideo category alongside them',
      ),
    );
  }
}

void _checkDisplayNameConsistency(
  Map<String, dynamic> exe,
  Map<String, dynamic> deb,
  Map<String, dynamic> appImage,
  List<ContractIssue> issues,
) {
  final names = <String, String?>{
    _windowsConfigPath: _stringAt(exe, 'display_name'),
    _debConfigPath: _stringAt(deb, 'display_name'),
    _appImageConfigPath: _stringAt(appImage, 'display_name'),
  };
  final distinct = names.values.whereType<String>().toSet();
  if (distinct.length > 1) {
    final detail = names.entries.map((e) => '${e.key}=${e.value}').join(', ');
    issues.add(
      ContractIssue(
        _windowsConfigPath,
        'display_name differs across platforms: $detail',
      ),
    );
  }
}

// --- version literals --------------------------------------------------------

/// Files under the three packaging directories, minus the vendored `.isl`
/// translations (which legitimately contain version-looking strings).
List<String> _packagingFiles(RepoView repo) {
  final files = <String>[];
  for (final platform in _platforms) {
    final root = '$platform/packaging';
    for (final target in repo.listDirectories(root)) {
      final dir = '$root/$target';
      for (final name in repo.listFiles(dir)) {
        if (!_isPackagingConfig(name)) continue;
        files.add('$dir/$name');
      }
    }
  }
  return files;
}

bool _isPackagingConfig(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.yaml') ||
      lower.endsWith('.yml') ||
      lower.endsWith('.iss');
}

/// The package version comes from pubspec.yaml only. A literal copy in a config
/// or template silently disagrees after the next release bump.
void _checkNoVersionLiterals(
  RepoView repo,
  Map<String, dynamic>? pubspec,
  List<ContractIssue> issues,
) {
  final version = _stringAt(pubspec, 'version');
  if (version == null) {
    issues.add(const ContractIssue(_pubspecPath, 'version is missing'));
    return;
  }
  final buildName = version.split('+').first;
  final pattern = RegExp('(?<![\\d.])${RegExp.escape(buildName)}(?!\\d)');

  for (final file in _packagingFiles(repo)) {
    final lines = repo.read(file).split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (_isComment(file, lines[i])) continue;
      if (!pattern.hasMatch(lines[i])) continue;
      issues.add(
        ContractIssue(
          file,
          'literal version "$buildName" in packaging configuration; the version '
          'must come from pubspec.yaml',
          line: i + 1,
        ),
      );
    }
  }
}

bool _isComment(String file, String line) {
  final trimmed = line.trimLeft();
  if (file.endsWith('.yaml') || file.endsWith('.yml')) {
    return trimmed.startsWith('#');
  }
  if (file.endsWith('.iss')) {
    return trimmed.startsWith(';') || trimmed.startsWith('//');
  }
  return false;
}

// --- packager pin ------------------------------------------------------------

void _checkPackagerPin(
  RepoView repo,
  GlobalFastforge fastforge,
  List<ContractIssue> issues,
) {
  final pubspec = repo.exists(_dryRunPubspecPath)
      ? _parseYamlMap(_dryRunPubspecPath, repo.read(_dryRunPubspecPath), issues)
      : null;
  final dependencies = pubspec?['dependencies'];
  final pinValue = dependencies is Map<String, dynamic>
      ? dependencies['flutter_app_packager']
      : null;
  final pin = pinValue is String
      ? pinValue
      : pinValue is Map<String, dynamic>
      ? pinValue['version'] as String?
      : null;
  if (pin == null) {
    issues.add(
      const ContractIssue(
        _dryRunPubspecPath,
        'dependencies.flutter_app_packager must pin the packager the dry run uses',
      ),
    );
  } else if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(pin)) {
    issues.add(
      ContractIssue(
        _dryRunPubspecPath,
        'flutter_app_packager must be an exact version, got "$pin"',
      ),
    );
  }

  final lock = repo.exists(_dryRunLockPath)
      ? _parseYamlMap(_dryRunLockPath, repo.read(_dryRunLockPath), issues)
      : null;
  final lockedPackager = _lockedVersion(lock, 'flutter_app_packager');

  if (fastforge.lock == null) {
    issues.add(
      const ContractIssue(
        kFastforgeGlobalLockPath,
        'cannot read the activated fastforge lock file; run `dart pub global '
        'activate fastforge $_expectedFastforgeVersion` (D7: fail instead of skipping)',
      ),
    );
  }
  final globalLock = fastforge.lock == null
      ? null
      : _parseYamlMap(kFastforgeGlobalLockPath, fastforge.lock!, issues);
  final globalPackager = _lockedVersion(globalLock, 'flutter_app_packager');

  final versions = <String, String?>{
    'dry run pin': pin,
    _dryRunLockPath: lockedPackager,
    kFastforgeGlobalLockPath: globalPackager,
  };
  if (pin != null && lockedPackager != null && pin != lockedPackager) {
    issues.add(
      ContractIssue(
        _dryRunLockPath,
        'flutter_app_packager is pinned to $pin but the lock resolved $lockedPackager; '
        'run `dart pub get` in tool/packaging/dry_run',
      ),
    );
  }
  if (lockedPackager != null &&
      globalPackager != null &&
      lockedPackager != globalPackager) {
    issues.add(
      ContractIssue(
        kFastforgeGlobalLockPath,
        'fastforge resolves flutter_app_packager $globalPackager but this repo locks '
        '$lockedPackager; the dry run would validate a different packager than the '
        'tag build ($versions)',
      ),
    );
  }

  if (fastforge.version == null) {
    issues.add(
      const ContractIssue(
        kFastforgePackageConfigPath,
        'cannot read the activated fastforge version; run `dart pub global '
        'activate fastforge $_expectedFastforgeVersion`',
      ),
    );
  } else {
    final activations = _fastforgeActivations(repo);
    if (activations.isEmpty) {
      issues.add(
        const ContractIssue(
          _setupFastforgeActionPath,
          'no workflow activates fastforge; every package job needs the pinned maker',
        ),
      );
    } else if (activations.length > 1) {
      issues.add(
        ContractIssue(
          _setupFastforgeActionPath,
          'fastforge is activated in more than one place (${activations.keys.join(', ')}); '
          'the activation must exist once so the dry run and the tag build cannot '
          'drift onto different makers',
        ),
      );
    } else {
      final version = activations.values.single;
      if (version != fastforge.version) {
        issues.add(
          ContractIssue(
            activations.keys.single,
            '${activations.keys.single} activates fastforge $version but '
            '${fastforge.version} is installed locally; the dry run and the tag '
            'build must use the same maker',
          ),
        );
      }
    }
  }
}

/// Every `dart pub global activate fastforge <version>` in the repository, keyed
/// by file. The activation has to exist exactly once (in the setup-fastforge
/// action) so every package job installs the same maker the dry run validates.
Map<String, String> _fastforgeActivations(RepoView repo) {
  final files = <String>[
    _setupFastforgeActionPath,
    ...repo
        .listFiles(_workflowsDir)
        .where((name) => name.endsWith('.yml') || name.endsWith('.yaml'))
        .map((name) => '$_workflowsDir/$name'),
  ];
  final activations = <String, String>{};
  for (final file in files) {
    if (!repo.exists(file)) continue;
    final match = RegExp(r'dart pub global activate fastforge\s+(\S+)')
        .firstMatch(repo.read(file));
    if (match != null) activations[file] = match.group(1)!;
  }
  return activations;
}

String? _lockedVersion(Map<String, dynamic>? lock, String package) {
  final packages = lock?['packages'];
  if (packages is! Map<String, dynamic>) return null;
  final entry = packages[package];
  if (entry is! Map<String, dynamic>) return null;
  return entry['version'] as String?;
}

// --- generic helpers ---------------------------------------------------------

int _lineOf(String content, int offset) =>
    '\n'.allMatches(content.substring(0, offset)).length + 1;

class _SectionBody {
  const new(this.headerLine, this.lines);

  /// 1-based line number of the section header.
  final int headerLine;
  final List<String> lines;
}

/// Returns the lines of a section, ending at the next line whose first
/// non-blank character is `[` — the same rule ISCC uses.
_SectionBody? _sectionBody(String content, String section) {
  final lines = content.split('\n');
  final header = RegExp(r'^\s*\[([^\]]*)\]');
  for (var i = 0; i < lines.length; i++) {
    final match = header.firstMatch(lines[i]);
    if (match == null) continue;
    if (match.group(1)!.trim().toLowerCase() != section.toLowerCase()) continue;
    final body = <String>[];
    for (var j = i + 1; j < lines.length; j++) {
      if (RegExp(r'^\s*\[').hasMatch(lines[j])) break;
      body.add(lines[j]);
    }
    return _SectionBody(i + 1, body);
  }
  return null;
}

/// Exposed for the fixture that guards the `^\[` vs `^\s*\[` trap (§3.5): an
/// indented `[` must end the section, exactly like ISCC.
List<String> sectionBodyLines(String content, String section) =>
    _sectionBody(content, section)?.lines ?? const <String>[];
