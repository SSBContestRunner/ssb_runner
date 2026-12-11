import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Writes `test/.coverage_all_files_test.dart`, a throwaway test that imports
/// every VM-reachable `lib/` library.
///
/// `flutter test --coverage` only instruments libraries a test loads, so a
/// library nobody imports silently disappears from the denominator. Importing
/// every library forces the VM to load it and emit `DA:<line>,0` records for
/// the lines no test executed, which is what makes the reported total honest
/// (docs/design/ci_coverage_and_static_analysis_design.md §3.1).
void generateCoverageAnchor({
  required String repoRoot,
  required List<String> excludePatterns,
  required String outputPath,
}) {
  final excludes = excludePatterns.map(Glob.new).toList(growable: false);
  final packageName = _packageName(repoRoot);
  final libDirectory = Directory(p.join(repoRoot, 'lib'));

  final libraries = <String>[];
  for (final entity in libDirectory.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    final relative = p.posix.joinAll(
      p.split(p.relative(entity.path, from: repoRoot)),
    );
    if (excludes.any((glob) => glob.matches(relative))) {
      continue;
    }
    if (_isPartFile(entity)) {
      continue;
    }
    libraries.add(relative);
  }
  libraries.sort();

  final buffer = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT EDIT.')
    ..writeln('//')
    ..writeln('// Temporary coverage anchor written by')
    ..writeln('// `dart run tool/ci/bin/coverage.dart anchor`, loaded by')
    ..writeln('// `flutter test --coverage`, then deleted. It is gitignored.')
    ..writeln('//')
    ..writeln(
      '// ignore_for_file: unused_import, directives_ordering, file_names',
    )
    ..writeln();
  for (final library in libraries) {
    // `lib/` is the package root, so `lib/audio/x.dart` is imported as
    // `package:ssb_runner/audio/x.dart`.
    final packagePath = library.substring('lib/'.length);
    buffer.writeln("import 'package:$packageName/$packagePath';");
  }
  buffer
    ..writeln()
    ..writeln('void main() {}')
    ..writeln();

  final output = File(p.join(repoRoot, outputPath));
  output.parent.createSync(recursive: true);
  output.writeAsStringSync(buffer.toString());

  stdout.writeln(
    'Coverage anchor: ${libraries.length} libraries -> $outputPath',
  );
}

String _packageName(String repoRoot) {
  final pubspec = loadYaml(
    File(p.join(repoRoot, 'pubspec.yaml')).readAsStringSync(),
  );
  final name = (pubspec as YamlMap)['name'] as String?;
  if (name == null) {
    throw StateError('pubspec.yaml has no name; cannot build imports.');
  }
  return name;
}

/// `part of` files are compiled through their owning library and cannot be
/// imported on their own.
bool _isPartFile(File file) {
  final head = file.readAsLinesSync().take(40).join('\n');
  return RegExp(r'^\s*part of\b', multiLine: true).hasMatch(head);
}
