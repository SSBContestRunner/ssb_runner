import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Target OS/architecture whose prebuilt Xiph libraries must be installed.
class PrebuildTarget {
  const new({required this.os, required this.arch});

  factory current() {
    final env = Platform.environment;
    final rawOs = (env['RUNNER_OS'] ?? '').toLowerCase();
    final rawArch = (env['RUNNER_ARCH'] ?? '').toLowerCase();
    final os = switch (rawOs) {
      'linux' => 'linux',
      'macos' => 'macos',
      'windows' => 'windows',
      '' => switch (Platform.operatingSystem) {
        'linux' => 'linux',
        'macos' => 'macos',
        'windows' => 'windows',
        _ => Platform.operatingSystem,
      },
      _ => rawOs,
    };
    var arch = switch (rawArch) {
      'x64' || 'x86_64' || 'amd64' => 'x64',
      'arm64' || 'aarch64' => 'arm64',
      'x86' || 'ia32' => 'ia32',
      _ => '',
    };
    if (arch.isEmpty && (os == 'linux' || os == 'macos')) {
      try {
        final result = Process.runSync('uname', <String>['-m']);
        final machine = (result.stdout as String).trim().toLowerCase();
        arch = switch (machine) {
          'x86_64' || 'amd64' => 'x64',
          'arm64' || 'aarch64' => 'arm64',
          'i386' || 'i686' => 'ia32',
          _ => machine,
        };
      } on Object {
        arch = 'unknown';
      }
    }
    if (arch.isEmpty) {
      arch = 'unknown';
    }
    return PrebuildTarget(os: os, arch: arch);
  }

  final String os;
  final String arch;

  @override
  String toString() => '$os/$arch';
}

/// Result of validating the upstream-installed Xiph prebuild inputs.
class PrebuildValidation {
  const new({
    required this.tag,
    required this.digest,
    required this.fileCount,
    required this.errors,
    required this.staleInputs,
    this.packageRoot,
  });

  final String tag;
  final String digest;
  final int fileCount;
  final List<String> errors;
  final List<String> staleInputs;
  final String? packageRoot;

  bool get valid => errors.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'valid': valid,
    'tag': tag,
    'digest': digest,
    'file_count': fileCount,
    'package_root': packageRoot,
    'errors': errors,
    'stale_inputs': staleInputs,
  };
}

/// Reads the pinned `prebuild_tag` from the root pubspec's hook config.
///
/// Pinning the upstream release tag fixes both the downloaded archive version
/// and its content; `latest` is rejected because it can move between runs.
String readPinnedPrebuildTag(String repoRoot) {
  final pubspec = File(p.join(repoRoot, 'pubspec.yaml'));
  if (!pubspec.existsSync()) {
    throw FormatException('pubspec.yaml not found under $repoRoot');
  }
  final root = loadYaml(pubspec.readAsStringSync());
  if (root is! YamlMap) {
    throw const FormatException('pubspec.yaml is not a YAML map');
  }
  final hooks = root['hooks'];
  final userDefines = hooks is YamlMap ? hooks['user_defines'] : null;
  final soloud = userDefines is YamlMap ? userDefines['flutter_soloud'] : null;
  final tag = soloud is YamlMap ? soloud['prebuild_tag'] : null;
  if (tag is! String || tag.trim().isEmpty) {
    throw const FormatException(
      'hooks.user_defines.flutter_soloud.prebuild_tag must pin the Xiph '
      'prebuild release tag',
    );
  }
  final trimmed = tag.trim();
  if (trimmed.toLowerCase() == 'latest') {
    throw const FormatException(
      'hooks.user_defines.flutter_soloud.prebuild_tag must not be "latest"',
    );
  }
  return trimmed;
}

/// Resolves the `flutter_soloud` package root through the resolved package
/// configuration instead of assuming a fixed pub-cache path.
String locateFlutterSoloudRoot(String repoRoot) {
  final configFile = File(
    p.join(repoRoot, '.dart_tool', 'package_config.json'),
  );
  if (!configFile.existsSync()) {
    throw FormatException(
      'Resolved package config not found: ${configFile.path}',
    );
  }
  final decoded = jsonDecode(configFile.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('package_config.json is not a JSON object');
  }
  final packages = decoded['packages'];
  if (packages is! List) {
    throw const FormatException('package_config.json has no packages list');
  }
  for (final entry in packages) {
    if (entry is! Map) {
      continue;
    }
    if (entry['name'] != 'flutter_soloud') {
      continue;
    }
    final rootUri = entry['rootUri'];
    if (rootUri is! String || rootUri.isEmpty) {
      throw const FormatException('flutter_soloud entry has no rootUri');
    }
    final resolved = configFile.parent.uri.resolve(rootUri);
    final path = resolved.scheme == 'file'
        ? resolved.toFilePath()
        : p.normalize(p.join(configFile.parent.path, rootUri));
    final packageRoot = p.normalize(path);
    if (!Directory(packageRoot).existsSync()) {
      throw FormatException(
        'Resolved flutter_soloud package root does not exist: $packageRoot',
      );
    }
    return packageRoot;
  }
  throw const FormatException(
    'package_config.json does not resolve package flutter_soloud',
  );
}

const List<String> _xiphLibs = <String>[
  'FLAC',
  'opus',
  'vorbisfile',
  'vorbisenc',
  'vorbis',
  'ogg',
];

const List<String> _requiredHeaders = <String>[
  'ogg/ogg.h',
  'ogg/config_types.h',
  'vorbis/codec.h',
  'opus/opus.h',
  'FLAC/all.h',
];

/// Known digests of the pinned upstream prebuild tree (content only).
///
/// The digest is computed from the same files the upstream hook validates:
/// headers, markers and target-architecture libraries. Entries are added per
/// platform once observed in CI so the release content is fixed alongside its
/// tag without writing any upstream marker ourselves.
const Map<String, String> pinnedPrebuildDigests = <String, String>{
  'v1.1.1/linux/x64':
      '24d35c01e27f8ce15adcfab57a8bf679cb04ec8f5c1ff3b485f43af56331e7d6',
};

const String _versionFileName = 'flutter_soloud_prebuild_version.txt';
const String _installMarkerFileName = 'flutter_soloud_prebuild_installed.txt';

/// Validates that the pinned Xiph prebuild is fully installed for [target].
///
/// The check reuses the upstream directory layout and marker files without
/// writing or modifying them: headers, marker/version tags and target
/// architecture libraries must all be present.
PrebuildValidation validatePrebuild({
  required String repoRoot,
  PrebuildTarget? target,
  Map<String, String> expectedDigests = pinnedPrebuildDigests,
}) {
  final resolvedTarget = target ?? PrebuildTarget.current();
  final errors = <String>[];
  final stale = <String>[];
  String tag;
  try {
    tag = readPinnedPrebuildTag(repoRoot);
  } on FormatException catch (error) {
    return PrebuildValidation(
      tag: '',
      digest: '',
      fileCount: 0,
      errors: <String>[error.message],
      staleInputs: stale,
    );
  }

  String packageRoot;
  try {
    packageRoot = locateFlutterSoloudRoot(repoRoot);
  } on FormatException catch (error) {
    return PrebuildValidation(
      tag: tag,
      digest: '',
      fileCount: 0,
      errors: <String>[error.message],
      staleInputs: stale,
    );
  }

  final prebuildRoot = p.join(
    packageRoot,
    '.dart_tool',
    'flutter_soloud',
    'xiph',
    'prebuild',
  );
  final includeDir = p.join(prebuildRoot, 'include');

  void checkFile(String path, String label) {
    final file = File(path);
    if (!file.existsSync()) {
      stale.add(path);
      errors.add('Missing $label: $path');
      return;
    }
    if (file.lengthSync() == 0) {
      stale.add(path);
      errors.add('Empty $label: $path');
    }
  }

  for (final header in _requiredHeaders) {
    checkFile(p.join(includeDir, header), 'Xiph header');
  }
  checkFile(
    p.join(includeDir, _installMarkerFileName),
    'include install marker',
  );
  checkFile(p.join(prebuildRoot, _versionFileName), 'prebuild version file');
  _checkTagFile(p.join(prebuildRoot, _versionFileName), tag, errors);
  _checkTagFile(p.join(includeDir, _installMarkerFileName), tag, errors);

  final String platformDir;
  final List<String> librarySuffixes;
  switch (resolvedTarget.os) {
    case 'macos':
      platformDir = p.join(prebuildRoot, 'macos');
      librarySuffixes = const <String>['.a'];
    case 'linux':
      if (resolvedTarget.arch != 'x64' && resolvedTarget.arch != 'arm64') {
        errors.add('Unsupported Linux target arch: ${resolvedTarget.arch}');
      }
      platformDir = p.join(prebuildRoot, 'linux', resolvedTarget.arch);
      librarySuffixes = const <String>['.so'];
    case 'windows':
      platformDir = p.join(prebuildRoot, 'windows');
      librarySuffixes = const <String>['.lib', '.dll'];
    default:
      platformDir = p.join(prebuildRoot, resolvedTarget.os);
      librarySuffixes = const <String>[];
      errors.add('Unsupported prebuild target OS: ${resolvedTarget.os}');
  }

  if (platformDir.isNotEmpty) {
    checkFile(
      p.join(platformDir, _installMarkerFileName),
      'platform install marker',
    );
    _checkTagFile(p.join(platformDir, _installMarkerFileName), tag, errors);
    for (final lib in _xiphLibs) {
      for (final suffix in librarySuffixes) {
        final path = p.join(platformDir, 'lib$lib$suffix');
        checkFile(path, 'Xiph $resolvedTarget library');
        if (File(path).existsSync() &&
            File(path).lengthSync() > 0 &&
            (suffix == '.so' || suffix == '.dll')) {
          final architectureError = _verifyArchitecture(
            path,
            resolvedTarget,
            suffix,
          );
          if (architectureError != null) {
            stale.add(path);
            errors.add(architectureError);
          }
        }
      }
    }
  }

  final digestResult = _digestPrebuildTree(prebuildRoot);
  final expectedDigest =
      expectedDigests['$tag/${resolvedTarget.os}/${resolvedTarget.arch}'];
  if (expectedDigest != null &&
      digestResult.$1.isNotEmpty &&
      digestResult.$1 != expectedDigest) {
    errors.add(
      'Prebuild digest ${digestResult.$1} does not match pinned digest '
      '$expectedDigest for $tag/${resolvedTarget.os}/${resolvedTarget.arch}',
    );
  }
  return PrebuildValidation(
    tag: tag,
    digest: digestResult.$1,
    fileCount: digestResult.$2,
    errors: errors,
    staleInputs: stale,
    packageRoot: packageRoot,
  );
}

void _checkTagFile(String path, String tag, List<String> errors) {
  final file = File(path);
  if (!file.existsSync()) {
    return;
  }
  final value = file.readAsStringSync().trim();
  if (value != tag && 'v$value' != tag && value != 'v$tag') {
    errors.add(
      'Prebuild marker $path says "$value", expected pinned tag "$tag"',
    );
  }
}

String? _verifyArchitecture(String path, PrebuildTarget target, String suffix) {
  final bytes = File(path).openSync();
  try {
    final length = bytes.lengthSync();
    if (suffix == '.so') {
      if (length < 20) {
        return 'Xiph library is too short to be ELF: $path';
      }
      final header = bytes.readSync(20);
      if (header.length < 20 ||
          header[0] != 0x7f ||
          header[1] != 0x45 ||
          header[2] != 0x4c ||
          header[3] != 0x46) {
        return 'Xiph library is not an ELF binary: $path';
      }
      final machine = header[18] | (header[19] << 8);
      final expected = switch (target.arch) {
        'x64' => 62,
        'arm64' => 183,
        _ => -1,
      };
      if (expected != -1 && machine != expected) {
        return 'Xiph library has the wrong ELF architecture '
            '($machine, expected $expected): $path';
      }
      return null;
    }
    if (suffix == '.dll') {
      if (length < 64) {
        return 'Xiph library is too short to be PE: $path';
      }
      final header = bytes.readSync(length < 4096 ? length : 4096);
      if (header[0] != 0x4d || header[1] != 0x5a) {
        return 'Xiph library is not a PE binary: $path';
      }
      if (header.length >= 64) {
        final peOffset =
            header[0x3c] |
            (header[0x3d] << 8) |
            (header[0x3e] << 16) |
            (header[0x3f] << 24);
        if (peOffset > 0 && peOffset + 6 <= header.length) {
          final machine = header[peOffset + 4] | (header[peOffset + 5] << 8);
          final expected = target.arch == 'arm64' ? 0xaa64 : 0x8664;
          if (machine != expected) {
            return 'Xiph library has the wrong PE architecture '
                '(0x${machine.toRadixString(16)}, expected '
                '0x${expected.toRadixString(16)}): $path';
          }
        }
      }
      return null;
    }
  } on FileSystemException catch (error) {
    return 'Could not read Xiph library $path: $error';
  } finally {
    bytes.closeSync();
  }
  return null;
}

(String, int) _digestPrebuildTree(String root) {
  final directory = Directory(root);
  if (!directory.existsSync()) {
    return ('', 0);
  }
  final files = <File>[];
  for (final entity in directory.listSync(recursive: true)) {
    if (entity is! File) {
      continue;
    }
    final relative = p.relative(entity.path, from: root).replaceAll(r'\', '/');
    if (relative.split('/').any((part) => part.startsWith('.staging-'))) {
      continue;
    }
    files.add(entity);
  }
  files.sort(
    (a, b) => p
        .relative(a.path, from: root)
        .compareTo(p.relative(b.path, from: root)),
  );
  final builder = BytesBuilder(copy: false);
  for (final file in files) {
    final relative = p.relative(file.path, from: root).replaceAll(r'\', '/');
    builder
      ..add(utf8.encode(relative))
      ..add(const <int>[0])
      ..add(file.readAsBytesSync())
      ..add(const <int>[0]);
  }
  return (sha256.convert(builder.takeBytes()).toString(), files.length);
}

/// Content/identity snapshot of the hooks runner records in the repository.
class HookSnapshot {
  const new(this.entries);

  final Map<String, String> entries;
}

/// Snapshots hook build records without touching `.lock` files.
HookSnapshot snapshotHookState(String repoRoot) {
  final root = Directory(p.join(repoRoot, '.dart_tool', 'hooks_runner'));
  final entries = <String, String>{};
  if (!root.existsSync()) {
    return HookSnapshot(entries);
  }
  final files = <File>[];
  for (final entity in root.listSync(recursive: true)) {
    if (entity is! File || entity.path.endsWith('.lock')) {
      continue;
    }
    final relative = p
        .relative(entity.path, from: root.path)
        .replaceAll(r'\', '/');
    if (relative.split('/').any((part) => part.startsWith('.staging-'))) {
      continue;
    }
    files.add(entity);
  }
  files.sort(
    (a, b) => p
        .relative(a.path, from: root.path)
        .compareTo(p.relative(b.path, from: root.path)),
  );
  for (final file in files) {
    final relative = p
        .relative(file.path, from: root.path)
        .replaceAll(r'\', '/');
    final stat = file.statSync();
    final digest = sha256.convert(file.readAsBytesSync()).toString();
    entries[relative] =
        '${stat.size}:${stat.modified.microsecondsSinceEpoch}:$digest';
  }
  return HookSnapshot(entries);
}

/// Paths whose hook record changed between two snapshots (ignoring locks).
List<String> changedHookRecords(HookSnapshot before, HookSnapshot after) {
  final changed = <String>{};
  for (final key in <String>{...before.entries.keys, ...after.entries.keys}) {
    if (before.entries[key] != after.entries[key]) {
      changed.add(key);
    }
  }
  final list = changed.toList()..sort();
  return list;
}

/// Inputs marked by hooks_runner with the "modified during build" sentinel.
List<String> staleHookInputs(String repoRoot) {
  final root = Directory(p.join(repoRoot, '.dart_tool', 'hooks_runner'));
  if (!root.existsSync()) {
    return const <String>[];
  }
  final stale = <String>{};
  for (final entity in root.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.json')) {
      continue;
    }
    if (!entity.path.endsWith('dependencies_hash_file.json')) {
      continue;
    }
    try {
      final decoded = jsonDecode(entity.readAsStringSync());
      if (decoded is! Map) {
        continue;
      }
      final fileSystem = decoded['file_system'];
      if (fileSystem is List) {
        for (final entry in fileSystem) {
          if (entry is! Map) {
            continue;
          }
          final hash = entry['hash'];
          final path = entry['path'];
          if (hash is num && (hash == 1 || hash == 0) && path is String) {
            stale.add(path);
          }
        }
      }
      final environment = decoded['environment'];
      if (environment is List) {
        for (final entry in environment) {
          if (entry is! Map) {
            continue;
          }
          final hash = entry['hash'];
          final key = entry['key'];
          if (hash is num && (hash == 1 || hash == 0) && key is String) {
            stale.add('env:$key');
          }
        }
      }
    } on Object {
      // Unreadable transient records are left for the next build to handle.
    }
  }
  final list = stale.toList()..sort();
  return list;
}
