import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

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
      final head = _signaturesOf(file);
      final base = _signaturesOf(parseSourceFile(file.path, baseContent));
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
    notes.add(
      'Stable core API compared against `$baseRef` '
      '(fan-in >= ${policy.stableFaninThreshold}).',
    );
  }

  return StaticCheckResult(
    name: 'Public API',
    findings: findings,
    notes: notes,
    counts: {'files': index.files.length},
  );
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
