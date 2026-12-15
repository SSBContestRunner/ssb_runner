import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// Policy file whose base revision decides whether the stable core API guard
/// was already in force.
const String _policyPath = 'tool/ci/static_checks.yaml';

/// The app entry point. Its only public symbol is `main`, which is called by
/// the framework rather than by another library, so the usage ratio would
/// always be 0% (docs/design/quality_gates_strict_implementation_design.md
/// §3.3).
const String _entryPoint = 'lib/main.dart';

/// Public-API hygiene and stability
/// (docs/design/quality_gates_strict.md §5, §11).
class PublicApiPolicy {
  new({required this.minUsagePercent, required this.stableFaninThreshold});

  final double minUsagePercent;
  final int stableFaninThreshold;
}

/// One public top-level symbol declared by a file.
class PublicSymbol {
  new({required this.name, required this.line});

  final String name;
  final int line;
}

/// Checks public-symbol usage, unused barrel exports and stable core APIs.
///
/// With [baseRef] the stable section compares each high fan-in library as a
/// whole, following `part` and `export` chains. The comparison is skipped when
/// the base policy does not enable the guard yet, so the PR that introduces it
/// does not report every existing signature as a break.
StaticCheckResult checkPublicApi({
  required RepoIndex index,
  required List<Glob> scope,
  required PublicApiPolicy policy,
  String? baseRef,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];

  final usages = <String, Set<String>>{};
  for (final file in index.files.values) {
    usages[file.path] = _identifierTokens(file.unit);
  }

  for (final file in index.files.values) {
    if (file.path == _entryPoint) {
      continue;
    }
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final symbols = publicSymbolsOf(file);
    if (symbols.isEmpty) {
      continue;
    }
    var used = 0;
    for (final symbol in symbols) {
      if (_isUsedElsewhere(symbol.name, file.path, index, usages)) {
        used++;
      }
    }
    final percent = used * 100 / symbols.length;
    if (percent < policy.minUsagePercent) {
      findings.add(
        StaticFinding(
          check: 'public-api',
          file: file.path,
          message:
              'Only ${percent.toStringAsFixed(1)}% of its ${symbols.length} '
              'public symbols are referenced outside the file '
              '(floor ${policy.minUsagePercent.toStringAsFixed(1)}%). Narrow '
              'the API or delete the dead symbols.',
        ),
      );
    }
  }

  // An explicitly re-exported symbol must be referenced somewhere other than
  // its defining file.
  for (final file in index.files.values) {
    if (file.path == _entryPoint) {
      continue;
    }
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    for (final directive in file.unit.directives.whereType<ExportDirective>()) {
      final targetPath = index.resolve(
        file.path,
        directive.uri.stringValue ?? '',
      );
      if (targetPath == null) {
        continue;
      }
      final target = index.files[targetPath];
      if (target == null) {
        continue;
      }
      for (final symbol in publicSymbolsOf(target)) {
        if (_isUsedElsewhere(symbol.name, targetPath, index, usages)) {
          continue;
        }
        findings.add(
          StaticFinding(
            check: 'public-api',
            file: file.path,
            line: file.lineOf(directive.offset),
            message:
                'Export of `${symbol.name}` from `$targetPath` has no '
                'external reference. Remove the export.',
          ),
        );
      }
    }
  }

  if (baseRef != null && baseRef.isNotEmpty) {
    if (_stableApiGuardEnabled(index.repoRoot, baseRef)) {
      _compareStableApi(
        index: index,
        scope: scope,
        policy: policy,
        baseRef: baseRef,
        findings: findings,
      );
      notes.add(
        'Stable core API compared against `$baseRef` '
        '(fan-in >= ${policy.stableFaninThreshold}).',
      );
    } else {
      notes.add(
        'Stable core API guard was not enabled at `$baseRef`; comparison '
        'skipped for the first landing PR.',
      );
    }
  }

  return StaticCheckResult(
    name: 'Public API',
    findings: findings,
    notes: notes,
    counts: {'files': index.files.length},
  );
}

/// Compares the stable core API of every high fan-in file against [baseRef].
///
/// Findings keep the HEAD file path of the compared library even when the
/// symbol moved into a part or behind a re-export.
void _compareStableApi({
  required RepoIndex index,
  required List<Glob> scope,
  required PublicApiPolicy policy,
  required String baseRef,
  required List<StaticFinding> findings,
}) {
  final fanIn = _fanIn(index);
  for (final file in index.files.values) {
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final incoming = fanIn[file.path] ?? 0;
    if (incoming < policy.stableFaninThreshold) {
      continue;
    }
    final baseContent = _showFile(index.repoRoot, baseRef, file.path);
    if (baseContent == null) {
      continue;
    }
    final head = _librarySignatures(file, index);
    final base = _baseLibrarySignatures(
      repoRoot: index.repoRoot,
      baseRef: baseRef,
      packageName: index.packageName,
      path: file.path,
      content: baseContent,
    );
    for (final entry in base.entries) {
      final headValue = head[entry.key];
      if (headValue == null) {
        findings.add(
          StaticFinding(
            check: 'public-api',
            file: file.path,
            message:
                '`${entry.key}` is part of the stable core API '
                '(fan-in $incoming) and was removed or renamed.',
          ),
        );
        continue;
      }
      if (_compatible(entry.value, headValue)) {
        continue;
      }
      findings.add(
        StaticFinding(
          check: 'public-api',
          file: file.path,
          message:
              '`${entry.key}` is part of the stable core API '
              '(fan-in $incoming) and its signature changed '
              'incompatibly. Only additive optional parameters are allowed.',
        ),
      );
    }
  }
}

/// Whether the stable core API guard was already part of the policy at
/// [baseRef].
///
/// The guard lands together with the first strict policy, so comparing the very
/// PR that introduces it against a base without `stable_fanin_threshold` would
/// flag every pre-existing signature as a break. A repository without a policy
/// file at [baseRef] (unit-test fixtures) keeps the comparison so the rule can
/// be exercised on its own.
bool _stableApiGuardEnabled(String repoRoot, String baseRef) {
  final content = _showFile(repoRoot, baseRef, _policyPath);
  if (content == null) {
    return true;
  }
  final config = loadYaml(content);
  final fileMetrics = config is YamlMap ? config['file_metrics'] : null;
  return fileMetrics is YamlMap &&
      fileMetrics.containsKey('stable_fanin_threshold');
}

/// Public top-level symbols of [file], excluding `@visibleForTesting`.
List<PublicSymbol> publicSymbolsOf(SourceFile file) {
  final symbols = <PublicSymbol>[];
  for (final declaration in file.unit.declarations) {
    if (_visibleForTesting(declaration)) {
      continue;
    }
    // Extensions are applied implicitly; their name never appears at a call
    // site, so a name-based usage scan would always report them as unused.
    if (declaration is ExtensionDeclaration) {
      continue;
    }
    final name = _declaredName(declaration);
    if (name == null || name.startsWith('_')) {
      continue;
    }
    symbols.add(
      PublicSymbol(name: name, line: file.lineOf(declaration.offset)),
    );
  }
  return symbols;
}

bool _visibleForTesting(CompilationUnitMember declaration) {
  for (final metadata in declaration.metadata) {
    if (metadata.name.name == 'visibleForTesting') {
      return true;
    }
  }
  return false;
}

String? _declaredName(CompilationUnitMember declaration) {
  return switch (declaration) {
    ClassDeclaration() => declaration.namePart.typeName.lexeme,
    EnumDeclaration() => declaration.namePart.typeName.lexeme,
    ExtensionTypeDeclaration() => declaration.namePart.typeName.lexeme,
    MixinDeclaration() => declaration.name.lexeme,
    FunctionDeclaration() => declaration.name.lexeme,
    TypeAlias() => declaration.name.lexeme,
    ExtensionDeclaration() => declaration.name?.lexeme,
    _ => null,
  };
}

bool _isUsedElsewhere(
  String symbol,
  String definingPath,
  RepoIndex index,
  Map<String, Set<String>> usages,
) {
  for (final entry in usages.entries) {
    if (entry.key == definingPath) {
      continue;
    }
    if (entry.value.contains(symbol)) {
      return true;
    }
  }
  return false;
}

Set<String> _identifierTokens(CompilationUnit unit) {
  final names = <String>{};
  var token = unit.beginToken;
  while (true) {
    if (token.type == TokenType.IDENTIFIER) {
      names.add(token.lexeme);
    }
    if (token.isEof) {
      break;
    }
    token = token.next!;
  }
  return names;
}

Map<String, int> _fanIn(RepoIndex index) {
  final fanIn = <String, int>{};
  for (final targets in index.internalGraph.values) {
    for (final target in targets) {
      fanIn[target] = (fanIn[target] ?? 0) + 1;
    }
  }
  return fanIn;
}

/// Signatures of [file] plus every file it reaches through `part` and `export`
/// directives, so a library split into parts or behind a re-export barrel is
/// compared as one unit instead of losing the symbols declared elsewhere.
///
/// A referenced file missing from [index] is read from disk, so the closure
/// matches the base snapshot even when the policy excludes the file from the
/// graph checks (generated `.g.dart` parts).
Map<String, String> _librarySignatures(SourceFile file, RepoIndex index) {
  final signatures = <String, String>{};
  final visited = <String>{};
  final pending = <SourceFile>[file];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    if (!visited.add(current.path)) {
      continue;
    }
    _mergeSignatures(signatures, _signaturesOf(current));
    for (final uri in _closureUris(current.unit)) {
      final resolved = _resolveUri(index.packageName, current.path, uri);
      if (resolved == null) {
        continue;
      }
      final indexed = index.files[resolved];
      if (indexed != null) {
        pending.add(indexed);
        continue;
      }
      final content = _readIfExists(index.repoRoot, resolved);
      if (content != null) {
        pending.add(parseSourceFile(resolved, content));
      }
    }
  }
  return signatures;
}

/// [_librarySignatures] for the [baseRef] revision of [path].
///
/// Base files are not part of the repository index, so relative URIs are
/// resolved against the referencing file and content is loaded from git.
Map<String, String> _baseLibrarySignatures({
  required String repoRoot,
  required String baseRef,
  required String packageName,
  required String path,
  required String content,
}) {
  final signatures = <String, String>{};
  final visited = <String>{};
  final pending = <(String, String)>[(path, content)];
  while (pending.isNotEmpty) {
    final (currentPath, source) = pending.removeLast();
    if (!visited.add(currentPath)) {
      continue;
    }
    final parsed = parseSourceFile(currentPath, source);
    _mergeSignatures(signatures, _signaturesOf(parsed));
    for (final uri in _closureUris(parsed.unit)) {
      final resolved = _resolveUri(packageName, currentPath, uri);
      if (resolved == null || visited.contains(resolved)) {
        continue;
      }
      final target = _showFile(repoRoot, baseRef, resolved);
      if (target != null) {
        pending.add((resolved, target));
      }
    }
  }
  return signatures;
}

/// URIs that keep a library together: `part` targets and `export` targets,
/// including the configuration branches of conditional directives.
List<String> _closureUris(CompilationUnit unit) {
  final uris = <String>[];
  for (final directive in unit.directives) {
    if (directive is PartDirective) {
      uris.add(directive.uri.stringValue ?? '');
    } else if (directive is ExportDirective) {
      uris.add(directive.uri.stringValue ?? '');
      for (final configuration in directive.configurations) {
        uris.add(configuration.uri.stringValue ?? '');
      }
    }
  }
  uris.removeWhere((uri) => uri.isEmpty);
  return uris;
}

/// Resolves a directive URI written in [fromPath] to a repository path.
///
/// Returns `null` for SDK libraries, third-party packages and URIs that cannot
/// be mapped onto a repository path.
String? _resolveUri(String packageName, String fromPath, String uri) {
  if (uri.startsWith('package:$packageName/')) {
    return 'lib/${uri.substring('package:$packageName/'.length)}';
  }
  if (uri.contains(':')) {
    return null;
  }
  return p.posix.normalize(p.posix.join(p.posix.dirname(fromPath), uri));
}

String? _readIfExists(String repoRoot, String path) {
  final file = File(p.join(repoRoot, path));
  return file.existsSync() ? file.readAsStringSync() : null;
}

/// Merges [extra] into [signatures]; the first declaration wins so the
/// canonical library file keeps precedence over its parts and barrels.
void _mergeSignatures(
  Map<String, String> signatures,
  Map<String, String> extra,
) {
  for (final entry in extra.entries) {
    signatures.putIfAbsent(entry.key, () => entry.value);
  }
}

/// `name` for top-level declarations and `Class.member` for public members.
Map<String, String> _signaturesOf(SourceFile file) {
  final signatures = <String, String>{};
  for (final declaration in file.unit.declarations) {
    final topName = _declaredName(declaration);
    if (topName == null || topName.startsWith('_')) {
      continue;
    }
    signatures[topName] = _normalize(
      file.content.substring(declaration.offset, _headerEnd(declaration)),
    );
    if (declaration is ClassDeclaration) {
      for (final member in declaration.body.members) {
        final name = switch (member) {
          MethodDeclaration() => member.name.lexeme,
          _ => null,
        };
        if (name == null || name.startsWith('_')) {
          continue;
        }
        signatures['$topName.$name'] = _normalize(
          file.content.substring(member.offset, _headerEnd(member)),
        );
      }
    }
  }
  return signatures;
}

int _headerEnd(AstNode declaration) {
  // Doc comments are not part of the main token chain (`beginToken` points at
  // the first comment), so start after them; otherwise the scan falls back to
  // the whole declaration and every body edit would look like a signature
  // change.
  var token = declaration is Declaration
      ? declaration.firstTokenAfterCommentAndMetadata
      : declaration.beginToken;
  while (!token.isEof) {
    if (token.lexeme == '{' || token.lexeme == '=>') {
      return token.offset;
    }
    if (token.offset >= declaration.end) {
      break;
    }
    final next = token.next;
    if (next == null) {
      break;
    }
    token = next;
  }
  return declaration.end;
}

String _normalize(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

bool _compatible(String base, String head) {
  if (base == head) {
    return true;
  }
  final baseCore = base.endsWith(')')
      ? base.substring(0, base.length - 1)
      : base;
  if (!head.startsWith(baseCore)) {
    return false;
  }
  final added = head.substring(baseCore.length);
  // Named parameters are optional by construction; only an additive `{ ... }`
  // before the closing parenthesis keeps the call sites source compatible.
  return added.contains('{') && added.contains('}');
}

String? _showFile(String repoRoot, String baseRef, String path) {
  final result = Process.runSync('git', <String>[
    'show',
    '$baseRef:$path',
  ], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    return null;
  }
  return result.stdout as String;
}
