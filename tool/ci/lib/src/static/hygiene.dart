import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

/// Anti-cheat and comment hygiene rules
/// (docs/design/quality_gates_strict.md §8).
class HygienePolicy {
  new({
    required this.requireTodoIssue,
    required this.banCommentedOutCode,
    required this.banPositionalBoolParams,
    required this.banExplicitDynamic,
    required this.banMirrors,
  });

  final bool requireTodoIssue;
  final bool banCommentedOutCode;
  final bool banPositionalBoolParams;
  final bool banExplicitDynamic;
  final bool banMirrors;
}

/// Runs every hygiene rule over [scope]; the source bans apply to `lib/` only.
StaticCheckResult checkHygiene({
  required RepoIndex index,
  required List<Glob> scope,
  required HygienePolicy policy,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];
  final todoPattern = RegExp(r'\b(TODO|FIXME)\b');
  final issuePattern = RegExp(r'(#\d+|issues/\d+)');
  var todos = 0;
  var commentedBlocks = 0;

  for (final file in index.files.values) {
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final isLib = file.path.startsWith('lib/');

    for (final comment in file.comments) {
      if (policy.requireTodoIssue &&
          todoPattern.hasMatch(comment.text) &&
          !issuePattern.hasMatch(comment.text)) {
        todos++;
        findings.add(
          StaticFinding(
            check: 'hygiene',
            file: file.path,
            line: comment.line,
            message:
                'Loose TODO/FIXME: link an issue (`#123` or `issues/123`) or '
                'delete the comment.',
          ),
        );
      }
    }

    if (policy.banCommentedOutCode) {
      commentedBlocks += _checkCommentedCode(file, findings);
    }

    if (!isLib) {
      continue;
    }
    if (policy.banMirrors) {
      for (final uri in file.importUris) {
        if (uri == 'dart:mirrors') {
          findings.add(
            StaticFinding(
              check: 'hygiene',
              file: file.path,
              message: '`dart:mirrors` is forbidden in production code.',
            ),
          );
        }
      }
    }
    if (policy.banExplicitDynamic) {
      final visitor = _DynamicVisitor();
      file.unit.accept(visitor);
      for (final offset in visitor.offsets) {
        findings.add(
          StaticFinding(
            check: 'hygiene',
            file: file.path,
            line: file.lineOf(offset),
            message:
                'Explicit `dynamic` is forbidden. Use `Object?` or a typed '
                'model.',
          ),
        );
      }
    }
    if (policy.banPositionalBoolParams) {
      final visitor = _BoolParamVisitor();
      file.unit.accept(visitor);
      for (final violation in visitor.violations) {
        findings.add(
          StaticFinding(
            check: 'hygiene',
            file: file.path,
            line: file.lineOf(violation),
            message:
                'Positional `bool` parameter. Use a named flag or an enum so '
                'call sites state their intent.',
          ),
        );
      }
    }
  }

  notes.add(
    'Hygiene: $todos loose TODO(s), $commentedBlocks commented-out code '
    'block(s).',
  );

  return StaticCheckResult(
    name: 'Hygiene',
    findings: findings,
    notes: notes,
    counts: {'files': index.files.length},
  );
}

int _checkCommentedCode(SourceFile file, List<StaticFinding> findings) {
  final lines = file.content.split('\n');
  var blocks = 0;
  var index = 0;
  while (index < lines.length) {
    final trimmed = lines[index].trimLeft();
    if (!_isCodeComment(trimmed)) {
      index++;
      continue;
    }
    final group = <String>[];
    final startLine = index + 1;
    while (index < lines.length) {
      final current = lines[index].trimLeft();
      if (!_isCodeComment(current)) {
        break;
      }
      group.add(current.substring(2).trim());
      index++;
    }
    if (group.length < 2) {
      continue;
    }
    final body = group.join('\n');
    if (!_looksLikeCode(body)) {
      continue;
    }
    final parsed = parseString(
      content: 'void _() {\n$body\n}',
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isNotEmpty) {
      continue;
    }
    blocks++;
    findings.add(
      StaticFinding(
        check: 'hygiene',
        file: file.path,
        line: startLine,
        message:
            'Commented-out code (${group.length} lines). Delete it; git keeps '
            'the history.',
      ),
    );
  }
  return blocks;
}

bool _isCodeComment(String trimmed) {
  if (!trimmed.startsWith('//')) {
    return false;
  }
  if (trimmed.startsWith('///')) {
    return false;
  }
  final body = trimmed.substring(2);
  if (body.contains('://')) {
    return false;
  }
  if (RegExp(r'^\s*(ignore|ignore_for_file):').hasMatch(body)) {
    return false;
  }
  return true;
}

bool _looksLikeCode(String body) {
  final lines = body.split('\n');
  for (final line in lines) {
    final value = line.trim();
    if (value.isEmpty) {
      continue;
    }
    if (value.endsWith(';') ||
        value.endsWith('{') ||
        value.endsWith('}') ||
        RegExp(
          '^(if|else|for|while|do|switch|case|return|throw|try|catch|'
          'finally|class|enum|mixin|extension|typedef|final|const|var|late|'
          r'await|yield)\b',
        ).hasMatch(value) ||
        RegExp(r'^[A-Za-z_][A-Za-z0-9_<>?,\s]*\s\([^)]*\)\s*\{?$')
            .hasMatch(value)) {
      return true;
    }
  }
  return false;
}

class _DynamicVisitor extends RecursiveAstVisitor<void> {
  final List<int> offsets = <int>[];

  @override
  void visitNamedType(NamedType node) {
    if (node.name.lexeme == 'dynamic') {
      offsets.add(node.offset);
    }
    super.visitNamedType(node);
  }
}

class _BoolParamVisitor extends RecursiveAstVisitor<void> {
  final List<int> violations = <int>[];

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (!node.isSetter && !_isOverride(node)) {
      _inspect(node.parameters, node.body);
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _inspect(node.functionExpression.parameters, node.functionExpression.body);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _inspect(node.parameters, node.body);
    super.visitConstructorDeclaration(node);
  }

  void _inspect(FormalParameterList? parameters, FunctionBody? body) {
    if (parameters == null) {
      return;
    }
    final boolNamed = <String>[];
    for (final parameter in parameters.parameters) {
      if (!_isBool(parameter)) {
        continue;
      }
      if (parameter.isPositional) {
        violations.add(parameter.offset);
      } else if (parameter.isNamed && parameter.name != null) {
        boolNamed.add(parameter.name!.lexeme);
      }
    }
    if (boolNamed.length >= 2 && body != null) {
      final conditions = _ifConditionNames(body);
      final flags = boolNamed.where(conditions.contains).toList();
      if (flags.length >= 2) {
        violations.add(body.offset);
      }
    }
  }

  static bool _isBool(FormalParameter parameter) {
    final type = parameter.type;
    return type is NamedType && type.name.lexeme == 'bool';
  }

  static bool _isOverride(MethodDeclaration node) {
    for (final metadata in node.metadata) {
      if (metadata.name.name == 'override') {
        return true;
      }
    }
    return false;
  }

  static Set<String> _ifConditionNames(FunctionBody body) {
    final visitor = _IfConditionVisitor();
    body.accept(visitor);
    return visitor.names;
  }
}

class _IfConditionVisitor extends RecursiveAstVisitor<void> {
  final Set<String> names = <String>{};

  @override
  void visitIfStatement(IfStatement node) {
    final expression = node.expression;
    if (expression is SimpleIdentifier) {
      names.add(expression.name);
    }
    super.visitIfStatement(node);
  }
}
