import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// A parsed Dart source file plus the import metadata the static checks need.
class SourceFile {
  new({
    required this.path,
    required this.content,
    required this.unit,
    required this.importUris,
  });

  /// Repository-relative POSIX path, e.g. `lib/audio/audio_engine.dart`.
  final String path;

  final String content;
  final CompilationUnit unit;

  /// Every URI an `import` / `export` / `part` directive can load, including
  /// the branch URIs of conditional imports. Missing branch URIs are what makes
  /// a regex based scanner report every `*_web.dart` file as dead code.
  final List<String> importUris;

  /// Comment tokens in source order, with the line they start on.
  late final List<SourceComment> comments = _commentsOf(unit);

  /// 1-based line of [offset].
  int lineOf(int offset) => unit.lineInfo.getLocation(offset).lineNumber;
}

class SourceComment {
  new({required this.text, required this.line});

  final String text;
  final int line;

  /// `// ignore: rule`, `// ignore_for_file: rule`, `// ignore: rule` (inline).
  RegExpMatch? get ignoreDirective =>
      RegExp(r'^//\s*(ignore_for_file|ignore):\s*(.*)$').firstMatch(text);
}

/// Lazily parsed view over the repository: which files exist and how they
/// import each other.
class RepoIndex {
  new _({
    required this.repoRoot,
    required this.packageName,
    required this.files,
  });

  factory load({
    required String repoRoot,
    required List<String> roots,
    required List<String> excludePatterns,
  }) {
    final excludes = excludePatterns.map(Glob.new).toList(growable: false);
    final files = <String, SourceFile>{};

    for (final root in roots) {
      final directory = Directory(p.join(repoRoot, root));
      if (!directory.existsSync()) {
        continue;
      }
      for (final entity in directory.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) {
          continue;
        }
        final relative = _relative(repoRoot, entity.path);
        if (files.containsKey(relative)) {
          continue;
        }
        if (excludes.any((glob) => glob.matches(relative))) {
          continue;
        }
        files[relative] = parseSourceFile(relative, entity.readAsStringSync());
      }
    }

    return RepoIndex._(
      repoRoot: repoRoot,
      packageName: _packageName(repoRoot),
      files: files,
    );
  }

  final String repoRoot;
  final String packageName;

  /// Repository-relative path to the parsed file, for every non-excluded file.
  final Map<String, SourceFile> files;

  /// Resolves a directive URI written in [fromPath] to a repository-relative
  /// path. Returns `null` for SDK libraries, third-party packages and files that
  /// do not exist.
  String? resolve(String fromPath, String uri) {
    final String candidate;
    if (uri.startsWith('package:$packageName/')) {
      candidate = 'lib/${uri.substring('package:$packageName/'.length)}';
    } else if (uri.contains(':')) {
      return null;
    } else {
      candidate = p.posix.normalize(
        p.posix.join(p.posix.dirname(fromPath), uri),
      );
    }
    return files.containsKey(candidate) ? candidate : null;
  }

  /// The internal import graph, restricted to files in this index.
  Map<String, Set<String>> get internalGraph {
    final graph = <String, Set<String>>{};
    for (final file in files.values) {
      final targets = <String>{};
      for (final uri in file.importUris) {
        final resolved = resolve(file.path, uri);
        if (resolved != null) {
          targets.add(resolved);
        }
      }
      graph[file.path] = targets;
    }
    return graph;
  }
}

SourceFile parseSourceFile(String path, String content) {
  final result = parseString(
    content: content,
    path: path,
    throwIfDiagnostics: false,
  );
  final uris = <String>[];
  for (final directive in result.unit.directives) {
    if (directive is NamespaceDirective) {
      uris.add(directive.uri.stringValue ?? '');
      for (final configuration in directive.configurations) {
        uris.add(configuration.uri.stringValue ?? '');
      }
    } else if (directive is PartDirective) {
      uris.add(directive.uri.stringValue ?? '');
    }
  }
  uris.removeWhere((uri) => uri.isEmpty);

  return SourceFile(
    path: path,
    content: content,
    unit: result.unit,
    importUris: uris,
  );
}

/// Parses the glob list stored under [key], or an empty list when absent.
List<Glob> parseGlobs(Object? key) {
  if (key == null) {
    return const <Glob>[];
  }
  return [for (final pattern in (key as YamlList)) Glob(pattern as String)];
}

/// Parses the string list stored under [key], or an empty list when absent.
List<String> parseStrings(Object? key) {
  if (key == null) {
    return const <String>[];
  }
  return [for (final value in (key as YamlList)) value as String];
}

String _relative(String repoRoot, String path) =>
    p.posix.joinAll(p.split(p.relative(path, from: repoRoot)));

String _packageName(String repoRoot) {
  final pubspec = loadYaml(
    File(p.join(repoRoot, 'pubspec.yaml')).readAsStringSync(),
  );
  final name = (pubspec as YamlMap)['name'] as String?;
  if (name == null) {
    throw StateError('pubspec.yaml has no name; cannot resolve imports.');
  }
  return name;
}

List<SourceComment> _commentsOf(CompilationUnit unit) {
  final comments = <SourceComment>[];
  var token = unit.beginToken;
  while (true) {
    Token? current = token.precedingComments;
    while (current != null) {
      comments.add(
        SourceComment(
          text: current.lexeme,
          line: unit.lineInfo.getLocation(current.offset).lineNumber,
        ),
      );
      current = current.next;
    }
    if (token.isEof) {
      break;
    }
    token = token.next!;
  }
  return comments;
}
