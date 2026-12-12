import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// Cyclomatic-complexity and size guard rails
/// (docs/design/ci_coverage_and_static_analysis_design.md §2.3).
class ComplexityPolicy {
  new({
    required this.maxCyclomatic,
    required this.maxNesting,
    required this.maxLines,
    required this.baseline,
  });

  factory parse(YamlMap yaml) {
    final baseline = <String, FunctionLimit>{};
    for (final entry in (yaml['baseline'] as YamlList?) ?? YamlList()) {
      final map = entry as YamlMap;
      final limit = FunctionLimit(
        file: map['file'] as String,
        name: map['name'] as String,
        cyclomatic: (map['cyclomatic'] as num?)?.toInt() ?? 0,
        nesting: (map['nesting'] as num?)?.toInt() ?? 0,
        lines: (map['lines'] as num?)?.toInt() ?? 0,
      );
      baseline['${limit.file}|${limit.name}'] = limit;
    }

    return ComplexityPolicy(
      maxCyclomatic: (yaml['max_cyclomatic'] as num?)?.toInt() ?? 15,
      maxNesting: (yaml['max_nesting'] as num?)?.toInt() ?? 4,
      maxLines: (yaml['max_lines'] as num?)?.toInt() ?? 80,
      baseline: baseline,
    );
  }

  final int maxCyclomatic;
  final int maxNesting;
  final int maxLines;

  /// Functions that were already over a limit when the gate landed. They may
  /// not get any worse, and the entry is lowered as they are cleaned up.
  final Map<String, FunctionLimit> baseline;
}

/// The recorded ceiling of one already-over-limit function.
class FunctionLimit {
  new({
    required this.file,
    required this.name,
    required this.cyclomatic,
    required this.nesting,
    required this.lines,
  });

  final String file;
  final String name;
  final int cyclomatic;
  final int nesting;
  final int lines;
}

class FunctionMetrics {
  new({
    required this.file,
    required this.name,
    required this.line,
    required this.cyclomatic,
    required this.cognitive,
    required this.nesting,
    required this.lines,
  });

  final String file;
  final String name;
  final int line;
  final int cyclomatic;
  final int cognitive;
  final int nesting;
  final int lines;

  bool exceeds(ComplexityPolicy policy) =>
      cyclomatic > policy.maxCyclomatic ||
      nesting > policy.maxNesting ||
      lines > policy.maxLines;

  String get summary => 'CC $cyclomatic, nesting $nesting, $lines lines';
}

/// Measures every named function/method/constructor and applies the policy.
StaticCheckResult checkComplexity({
  required RepoIndex index,
  required List<Glob> scope,
  required ComplexityPolicy policy,
  required void Function(FunctionMetrics metrics) onMeasured,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];
  final measured = <String, FunctionMetrics>{};

  for (final file in index.files.values) {
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final collector = _FunctionCollector(file);
    file.unit.accept(collector);
    for (final metrics in collector.metrics) {
      onMeasured(metrics);
      measured['${metrics.file}|${metrics.name}'] = metrics;
    }
  }

  for (final metrics in measured.values) {
    final limit = policy.baseline['${metrics.file}|${metrics.name}'];
    if (limit == null) {
      if (!metrics.exceeds(policy)) {
        continue;
      }
      findings.add(
        StaticFinding(
          check: 'complexity',
          file: metrics.file,
          line: metrics.line,
          message:
              '`${metrics.name}` exceeds the limits '
              '(CC ${metrics.cyclomatic} > ${policy.maxCyclomatic}, nesting '
              '${metrics.nesting} > ${policy.maxNesting}, '
              '${metrics.lines} lines > ${policy.maxLines}). Split it up.',
        ),
      );
      continue;
    }

    if (metrics.cyclomatic > limit.cyclomatic ||
        metrics.nesting > limit.nesting ||
        metrics.lines > limit.lines) {
      findings.add(
        StaticFinding(
          check: 'complexity',
          file: metrics.file,
          line: metrics.line,
          message:
              '`${metrics.name}` got worse (now ${metrics.summary}; recorded '
              'CC ${limit.cyclomatic}, nesting ${limit.nesting}, '
              '${limit.lines} lines). Existing debt may not grow.',
        ),
      );
      continue;
    }

    if (metrics.cyclomatic < limit.cyclomatic ||
        metrics.nesting < limit.nesting ||
        metrics.lines < limit.lines) {
      notes.add(
        '`${metrics.file}` `${metrics.name}` is under its recorded ceiling '
        '(${metrics.summary}); lower the `baseline` entry.',
      );
    }
  }

  for (final key in policy.baseline.keys) {
    if (!measured.containsKey(key)) {
      notes.add(
        'Stale `baseline` entry `${policy.baseline[key]!.file}` '
        '`${policy.baseline[key]!.name}`: no such function any more. Remove it.',
      );
    }
  }

  return StaticCheckResult(
    name: 'Complexity guard rails',
    findings: findings,
    notes: notes,
    counts: {'functions': measured.length, 'baseline': policy.baseline.length},
  );
}

class _FunctionCollector extends RecursiveAstVisitor<void> {
  new(this.file);

  final SourceFile file;
  final List<FunctionMetrics> metrics = <FunctionMetrics>[];

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _record(node.name.lexeme, node, node.functionExpression.body);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _record('${_ownerOf(node)}.${node.name.lexeme}', node, node.body);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final owner = _ownerOf(node);
    final name = node.name == null ? owner : '$owner.${node.name!.lexeme}';
    _record(name, node, node.body);
    super.visitConstructorDeclaration(node);
  }

  /// `Class.method` is the identity the baseline is keyed on, so a class with
  /// several `build` methods does not collide.
  String _ownerOf(Declaration node) {
    final container = node.parent;
    final declaration = container is BlockClassBody
        ? container.parent
        : container;
    return switch (declaration) {
      ClassDeclaration() => declaration.namePart.typeName.lexeme,
      MixinDeclaration() => declaration.name.lexeme,
      ExtensionDeclaration() => declaration.name?.lexeme ?? 'extension',
      _ => 'top-level',
    };
  }

  void _record(String name, AstNode node, FunctionBody? body) {
    if (body == null) {
      return;
    }
    final visitor = _BodyMetrics();
    body.accept(visitor);
    final cognitiveVisitor = _CognitiveComplexityVisitor();
    body.accept(cognitiveVisitor);
    metrics.add(
      FunctionMetrics(
        file: file.path,
        name: name,
        line: file.lineOf(node.offset),
        cyclomatic: visitor.decisions + 1,
        cognitive: cognitiveVisitor.score,
        nesting: visitor.maxDepth,
        lines: _effectiveLines(file.content, body),
      ),
    );
  }
}

/// Counts non-empty, non-comment source lines in [source].
int countEffectiveLines(String source) {
  var count = 0;
  var inBlockComment = false;
  for (final line in source.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    if (inBlockComment) {
      final endIndex = trimmed.indexOf('*/');
      if (endIndex != -1) {
        inBlockComment = false;
        final trailing = trimmed.substring(endIndex + 2).trim();
        if (trailing.isNotEmpty && !trailing.startsWith('//')) {
          count++;
        }
      }
      continue;
    }
    if (trimmed.startsWith('//')) {
      continue;
    }
    if (trimmed.startsWith('/*')) {
      final endIndex = trimmed.indexOf('*/', 2);
      if (endIndex == -1) {
        inBlockComment = true;
      } else {
        final trailing = trimmed.substring(endIndex + 2).trim();
        if (trailing.isNotEmpty && !trailing.startsWith('//')) {
          count++;
        }
      }
      continue;
    }
    if (trimmed.startsWith('*')) {
      continue;
    }
    count++;
  }
  return count;
}

int _effectiveLines(String source, FunctionBody body) {
  final text = source.substring(body.offset, body.end);
  var count = 0;
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('//') ||
        trimmed.startsWith('/*') ||
        trimmed.startsWith('*')) {
      continue;
    }
    count++;
  }
  return count;
}

/// Counts decision points and the deepest nesting of control flow and closures
/// inside one function body.
class _BodyMetrics extends RecursiveAstVisitor<void> {
  int decisions = 0;
  int maxDepth = 0;
  int _depth = 0;

  void _nested(void Function() visit) {
    _depth++;
    if (_depth > maxDepth) {
      maxDepth = _depth;
    }
    visit();
    _depth--;
  }

  @override
  void visitIfStatement(IfStatement node) {
    decisions++;
    _nested(() => super.visitIfStatement(node));
  }

  @override
  void visitIfElement(IfElement node) {
    decisions++;
    _nested(() => super.visitIfElement(node));
  }

  @override
  void visitForStatement(ForStatement node) {
    decisions++;
    _nested(() => super.visitForStatement(node));
  }

  @override
  void visitForElement(ForElement node) {
    decisions++;
    _nested(() => super.visitForElement(node));
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    decisions++;
    _nested(() => super.visitWhileStatement(node));
  }

  @override
  void visitDoStatement(DoStatement node) {
    decisions++;
    _nested(() => super.visitDoStatement(node));
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    _nested(() => super.visitSwitchStatement(node));
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    _nested(() => super.visitSwitchExpression(node));
  }

  @override
  void visitSwitchCase(SwitchCase node) {
    decisions++;
    _nested(() => super.visitSwitchCase(node));
  }

  @override
  void visitSwitchPatternCase(SwitchPatternCase node) {
    decisions++;
    _nested(() => super.visitSwitchPatternCase(node));
  }

  @override
  void visitCatchClause(CatchClause node) {
    decisions++;
    _nested(() => super.visitCatchClause(node));
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    decisions++;
    super.visitConditionalExpression(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    if (node.operator.type.name == 'AMPERSAND_AMPERSAND' ||
        node.operator.type.name == 'BAR_BAR') {
      decisions++;
    }
    super.visitBinaryExpression(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    _nested(() => super.visitFunctionExpression(node));
  }

  @override
  void visitTryStatement(TryStatement node) {
    _nested(() => super.visitTryStatement(node));
  }
}

/// Computes pure-AST Sonar-style cognitive complexity inside one function body.
class _CognitiveComplexityVisitor extends RecursiveAstVisitor<void> {
  int score = 0;
  int _nesting = 0;

  void _inNesting(void Function() visit) {
    _nesting++;
    visit();
    _nesting--;
  }

  @override
  void visitIfStatement(IfStatement node) {
    final parent = node.parent;
    final isElseIf = parent is IfStatement && parent.elseStatement == node;
    score += isElseIf ? 1 : 1 + _nesting;

    node.expression.accept(this);
    node.caseClause?.accept(this);
    _inNesting(() => node.thenStatement.accept(this));

    final elseStatement = node.elseStatement;
    if (elseStatement != null) {
      if (elseStatement is IfStatement) {
        elseStatement.accept(this);
      } else {
        score += 1;
        _inNesting(() => elseStatement.accept(this));
      }
    }
  }

  @override
  void visitIfElement(IfElement node) {
    final parent = node.parent;
    final isElseIf = parent is IfElement && parent.elseElement == node;
    score += isElseIf ? 1 : 1 + _nesting;

    node.expression.accept(this);
    node.caseClause?.accept(this);
    _inNesting(() => node.thenElement.accept(this));

    final elseElement = node.elseElement;
    if (elseElement != null) {
      if (elseElement is IfElement) {
        elseElement.accept(this);
      } else {
        score += 1;
        _inNesting(() => elseElement.accept(this));
      }
    }
  }

  @override
  void visitForStatement(ForStatement node) {
    score += 1 + _nesting;
    node.forLoopParts.accept(this);
    _inNesting(() => node.body.accept(this));
  }

  @override
  void visitForElement(ForElement node) {
    score += 1 + _nesting;
    node.forLoopParts.accept(this);
    _inNesting(() => node.body.accept(this));
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    score += 1 + _nesting;
    node.condition.accept(this);
    _inNesting(() => node.body.accept(this));
  }

  @override
  void visitDoStatement(DoStatement node) {
    score += 1 + _nesting;
    _inNesting(() => node.body.accept(this));
    node.condition.accept(this);
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    score += 1 + _nesting;
    _inNesting(() => super.visitSwitchStatement(node));
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    score += 1 + _nesting;
    _inNesting(() => super.visitSwitchExpression(node));
  }

  @override
  void visitCatchClause(CatchClause node) {
    score += 1 + _nesting;
    _inNesting(() => super.visitCatchClause(node));
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    score += 1 + _nesting;
    node.condition.accept(this);
    _inNesting(() {
      node.thenExpression.accept(this);
      node.elseExpression.accept(this);
    });
  }

  @override
  void visitBreakStatement(BreakStatement node) {
    if (node.label != null) {
      score += 1;
    }
    super.visitBreakStatement(node);
  }

  @override
  void visitContinueStatement(ContinueStatement node) {
    if (node.label != null) {
      score += 1;
    }
    super.visitContinueStatement(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    _inNesting(() => super.visitFunctionExpression(node));
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final opName = node.operator.type.name;
    if (opName == 'AMPERSAND_AMPERSAND' || opName == 'BAR_BAR') {
      final parentLogicalOp = _enclosingLogicalOperator(node);
      if (parentLogicalOp != opName) {
        score += 1;
      }
    }
    super.visitBinaryExpression(node);
  }

  String? _enclosingLogicalOperator(BinaryExpression node) {
    var current = node.parent;
    while (current is ParenthesizedExpression) {
      current = current.parent;
    }
    if (current is BinaryExpression) {
      final name = current.operator.type.name;
      if (name == 'AMPERSAND_AMPERSAND' || name == 'BAR_BAR') {
        return name;
      }
    }
    return null;
  }
}
