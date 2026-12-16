import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/preflight/errors.dart';

/// One executable plus any leading arguments (for example `fvm dart`).
class ToolCommand {
  const new({required this.executable, this.leadingArgs = const <String>[]});

  final String executable;
  final List<String> leadingArgs;

  String get displayName => <String>[executable, ...leadingArgs].join(' ');
}

/// The Dart and Flutter commands resolved for the current checkout.
class Toolchain {
  const new({required this.dart, required this.flutter});

  /// Resolution priority: `fvm` when `.fvmrc` exists, then the checkout-local
  /// or home FVM SDK, then `dart`/`flutter` on PATH.
  factory resolve({
    required String repoRoot,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final version = _flutterVersion(repoRoot);
    final fvm = whichExecutable('fvm', env);
    if (version != null && fvm != null) {
      return Toolchain(
        dart: ToolCommand(executable: fvm, leadingArgs: const <String>['dart']),
        flutter: ToolCommand(
          executable: fvm,
          leadingArgs: const <String>['flutter'],
        ),
      );
    }

    final binDirectories = <String>[
      if (version != null) p.join(repoRoot, '.fvm', 'flutter_sdk', 'bin'),
      if (version != null && env['HOME'] != null)
        p.join(env['HOME']!, 'fvm', 'versions', version, 'bin'),
    ];
    for (final directory in binDirectories) {
      final dartPath = _executableIn(directory, 'dart');
      final flutterPath = _executableIn(directory, 'flutter');
      if (dartPath != null && flutterPath != null) {
        return Toolchain(
          dart: ToolCommand(executable: dartPath),
          flutter: ToolCommand(executable: flutterPath),
        );
      }
    }

    final pathDart = whichExecutable('dart', env);
    final pathFlutter = whichExecutable('flutter', env);
    if (pathDart != null && pathFlutter != null) {
      return Toolchain(
        dart: ToolCommand(executable: pathDart),
        flutter: ToolCommand(executable: pathFlutter),
      );
    }
    throw const PreflightException(
      'Unable to locate Dart and Flutter. Run `fvm install` or add '
      '`flutter` and `dart` to PATH.',
    );
  }

  final ToolCommand dart;
  final ToolCommand flutter;
}

/// Resolves optional local tools such as actionlint, npm and ruff.
class CommandLocator {
  const new({required this.environment});

  factory fromEnvironment([Map<String, String>? environment]) {
    return CommandLocator(environment: environment ?? Platform.environment);
  }

  final Map<String, String> environment;

  String? which(String name) => whichExecutable(name, environment);
}

/// Finds [name] on the PATH in [environment].
String? whichExecutable(String name, Map<String, String> environment) {
  final pathValue = environment['PATH'];
  if (pathValue == null || pathValue.isEmpty) {
    return null;
  }
  final separator = Platform.isWindows ? ';' : ':';
  final extensions = Platform.isWindows
      ? const <String>['.exe', '.bat', '.cmd', '']
      : const <String>[''];
  for (final directory in pathValue.split(separator)) {
    if (directory.isEmpty) {
      continue;
    }
    for (final extension in extensions) {
      final candidate = p.join(directory, '$name$extension');
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
  }
  return null;
}

String? _executableIn(String directory, String name) {
  final extensions = Platform.isWindows
      ? const <String>['', '.bat', '.cmd']
      : const <String>[''];
  for (final extension in extensions) {
    final candidate = p.join(directory, '$name$extension');
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }
  return null;
}

String? _flutterVersion(String repoRoot) {
  final file = File(p.join(repoRoot, '.fvmrc'));
  if (!file.existsSync()) {
    return null;
  }
  final content = file.readAsStringSync();
  try {
    final decoded = jsonDecode(content);
    if (decoded is Map && decoded['flutter'] is String) {
      final value = (decoded['flutter'] as String).trim();
      return value.isEmpty ? null : value;
    }
  } on FormatException {
    // Fall back to a lenient read below for non-JSON .fvmrc variants.
  }
  final match = RegExp(r'"flutter"\s*:\s*"([^"]+)"').firstMatch(content);
  return match?.group(1);
}
