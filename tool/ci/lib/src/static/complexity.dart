import 'dart:math' as math;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// Function-level guard rails: cyclomatic and cognitive complexity, nesting,
/// effective lines, parameter count, boolean-operator density, switch size,
/// return points and guard clauses
/// (docs/design/quality_gates_strict.md §2-§3).
class ComplexityPolicy {
  new({
    required this.maxCyclomatic,
    required this.maxCognitive,
    required this.maxNesting,
    required this.maxLines,
    required this.maxWidgetBuildLines,
    required this.maxParams,
    required this.maxBooleanOps,
    required this.maxSwitchCases,
    required this.maxReturns,
    required this.enforceGuardClauses,
    required this.baseline,
  });

  factory parse(YamlMap yaml) {
    final baseline = <String, FunctionLimit>{};
    for (final key in const ['baseline', 'frozen']) {
      for (final entry in (yaml[key] as YamlList?) ?? YamlList()) {
        final map = entry as YamlMap;
        final limit = FunctionLimit(
          file: map['file'] as String,
          name: map['name'] as String,
          cyclomatic: (map['cyclomatic'] as num?)?.toInt() ?? 0,
          nesting: (map['nesting'] as num?)?.toInt() ?? 0,
          lines: (map['lines'] as num?)?.toInt() ?? 0,
          cognitive: (map['cognitive'] as num?)?.toInt(),
          params: (map['params'] as num?)?.toInt(),
          booleanOps: (map['boolean_ops'] as num?)?.toInt(),
          switchCases: (map['switch_cases'] as num?)?.toInt(),
          returns: (map['returns'] as num?)?.toInt(),
        );
        baseline['${limit.file}|${limit.name}'] = limit;
      }
    }

    final maxLines = (yaml['max_lines'] as num?)?.toInt() ?? 50;
    return ComplexityPolicy(
      maxCyclomatic: (yaml['max_cyclomatic'] as num?)?.toInt() ?? 10,
      maxCognitive: (yaml['max_cognitive'] as num?)?.toInt(),
      maxNesting: (yaml['max_nesting'] as num?)?.toInt() ?? 3,
      maxLines: maxLines,
      maxWidgetBuildLines: (yaml['max_widget_build_lines'] as num?)?.toInt(),
      maxParams: (yaml['max_params'] as num?)?.toInt(),
      maxBooleanOps: (yaml['max_boolean_ops'] as num?)?.toInt(),
      maxSwitchCases: (yaml['max_switch_cases'] as num?)?.toInt(),
      maxReturns: (yaml['max_returns'] as num?)?.toInt(),
      enforceGuardClauses: (yaml['enforce_guard_clauses'] as bool?) ?? false,
      baseline: baseline,
    );
  }

  final int maxCyclomatic;
  final int? maxCognitive;
  final int maxNesting;

  /// Limit for ordinary functions, methods and constructors.
  final int maxLines;

  /// Limit for a Widget/State `build` method; falls back to [maxLines] when
  /// the policy does not set it.
  final int? maxWidgetBuildLines;

  final int? maxParams;
  final int? maxBooleanOps;
  final int? maxSwitchCases;
  final int? maxReturns;
  final bool enforceGuardClauses;

  /// Functions that were already over a limit when the gate landed. They may
  /// not get any worse, and the entry is lowered as they are cleaned up.
  final Map<String, FunctionLimit> baseline;

  /// Every dimension of one function that exceeds the policy.
  List<String> violationsOf(FunctionMetrics metrics) =>
      metrics.violations(this);
}

/// The recorded ceiling of one already-over-limit function.
class FunctionLimit {
  new({
    required this.file,
    required this.name,
    required this.cyclomatic,
    required this.nesting,
    required this.lines,
    this.cognitive,
    this.params,
    this.booleanOps,
    this.switchCases,
    this.returns,
  });

  final String file;
  final String name;
  final int cyclomatic;
  final int nesting;
  final int lines;
  final int? cognitive;
  final int? params;
  final int? booleanOps;
  final int? switchCases;
  final int? returns;

  /// True when [metrics] is worse than any recorded ceiling.
  bool exceededBy(FunctionMetrics metrics) =>
      metrics.cyclomatic > cyclomatic ||
      metrics.nesting > nesting ||
      metrics.lines > lines ||
      (cognitive != null && metrics.cognitive > cognitive!) ||
      (params != null && metrics.params > params!) ||
      (booleanOps != null && metrics.booleanOps > booleanOps!) ||
      (switchCases != null && metrics.switchCases > switchCases!) ||
      (returns != null && metrics.returnPoints > returns!);

  /// True when [metrics] dropped below any recorded ceiling.
  bool tightenedBy(FunctionMetrics metrics) =>
      metrics.cyclomatic < cyclomatic ||
      metrics.nesting < nesting ||
      metrics.lines < lines ||
      (cognitive != null && metrics.cognitive < cognitive!) ||
      (params != null && metrics.params < params!) ||
      (booleanOps != null && metrics.booleanOps < booleanOps!) ||
      (switchCases != null && metrics.switchCases < switchCases!) ||
      (returns != null && metrics.returnPoints < returns!);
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
    required this.params,
    required this.booleanOps,
    required this.switchCases,
    required this.returnPoints,
    required this.guardClauseViolations,
    required this.isWidgetBuild,
  });

  final String file;
  final String name;
  final int line;
  final int cyclomatic;
  final int cognitive;
  final int nesting;
  final int lines;
  final int params;
  final int booleanOps;
  final int switchCases;
  final int returnPoints;
  final int guardClauseViolations;
  final bool isWidgetBuild;

  int get lineLimit => isWidgetBuild ? -1 : lines;

  bool exceeds(ComplexityPolicy policy) => violations(policy).isNotEmpty;

  List<String> violations(ComplexityPolicy policy) {
    final result = <String>[];
    if (cyclomatic > policy.maxCyclomatic) {
      result.add('CC $cyclomatic > ${policy.maxCyclomatic}');
    }
    final maxCognitive = policy.maxCognitive;
    if (maxCognitive != null && cognitive > maxCognitive) {
      result.add('cognitive $cognitive > $maxCognitive');
    }
    if (nesting > policy.maxNesting) {
      result.add('nesting $nesting > ${policy.maxNesting}');
    }
    final lineLimit = isWidgetBuild
        ? (policy.maxWidgetBuildLines ?? policy.maxLines)
        : policy.maxLines;
    if (lines > lineLimit) {
      result.add('$lines lines > $lineLimit');
    }
    final maxParams = policy.maxParams;
    if (maxParams != null && params > maxParams) {
      result.add('$params params > $maxParams');
    }
    final maxBooleanOps = policy.maxBooleanOps;
    if (maxBooleanOps != null && booleanOps > maxBooleanOps) {
      result.add('$booleanOps boolean ops > $maxBooleanOps');
    }
    final maxSwitchCases = policy.maxSwitchCases;
    if (maxSwitchCases != null && switchCases > maxSwitchCases) {
      result.add('$switchCases switch cases > $maxSwitchCases');
    }
    final maxReturns = policy.maxReturns;
    if (maxReturns != null && returnPoints > maxReturns) {
      result.add('$returnPoints returns > $maxReturns');
    }
    if (policy.enforceGuardClauses && guardClauseViolations > 0) {
      result.add('$guardClauseViolations non-guard if/else branch(es)');
    }
    return result;
  }

  String get summary =>
      'CC $cyclomatic, cognitive $cognitive, nesting $nesting, '
      '$lines lines, $params params, $booleanOps boolean ops, '
      '$switchCases switch cases, $returnPoints returns';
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
      final violations = metrics.violations(policy);
      if (violations.isEmpty) {
        continue;
      }
      findings.add(
        StaticFinding(
          check: 'complexity',
          file: metrics.file,
          line: metrics.line,
          message:
              '`${metrics.name}` exceeds the limits '
              '(${violations.join(', ')}). Split it up.',
        ),
      );
      continue;
    }

    if (limit.exceededBy(metrics)) {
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

    if (limit.tightenedBy(metrics)) {
      findings.add(
        StaticFinding(
          check: 'complexity',
          file: metrics.file,
          line: metrics.line,
          message:
              'Stale `baseline` entry: `${metrics.name}` is under its recorded '
              'ceiling (${metrics.summary}). Remove the entry.',
        ),
      );
    }
  }

  for (final key in policy.baseline.keys) {
    if (!measured.containsKey(key)) {
      findings.add(
        StaticFinding(
          check: 'complexity',
          file: policy.baseline[key]!.file,
          message:
              'Stale `baseline` entry `${policy.baseline[key]!.file}` '
              '`${policy.baseline[key]!.name}`: no such function any more. '
              'Remove it.',
        ),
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
    _record(
      node.name.lexeme,
      node,
      node.functionExpression.body,
      node.functionExpression.parameters,
      node.returnType,
      node,
    );
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _record(
      '${_ownerOf(node)}.${node.name.lexeme}',
      node,
      node.body,
      node.parameters,
      node.returnType,
      node,
    );
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final owner = _ownerOf(node);
    final name = node.name == null ? owner : '$owner.${node.name!.lexeme}';
    _record(name, node, node.body, node.parameters, null, node);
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

  void _record(
    String name,
    AstNode node,
    FunctionBody? body,
    FormalParameterList? parameters,
    TypeAnnotation? returnType,
    AstNode declaration,
  ) {
    if (body == null) {
      return;
    }
    final visitor = _BodyMetrics();
    body.accept(visitor);
    final cognitiveVisitor = _CognitiveComplexityVisitor();
    body.accept(cognitiveVisitor);
    final params = parameters?.parameters.length ?? 0;
    final isWidgetBuild =
        name.endsWith('.build') &&
        (returnType is NamedType && returnType.name.lexeme == 'Widget' ||
            _enclosingIsWidget(declaration));

    metrics.add(
      FunctionMetrics(
        file: file.path,
        name: name,
        line: file.lineOf(node.offset),
        cyclomatic: visitor.decisions + 1,
        cognitive: cognitiveVisitor.score,
        nesting: visitor.maxDepth,
        lines: countEffectiveLines(
          file.content.substring(body.offset, body.end),
        ),
        params: params,
        booleanOps: _BodyMetrics._maxLogicalOperators(body),
        switchCases: visitor.maxSwitchCases,
        returnPoints: _BodyMetrics._countReturns(body),
        guardClauseViolations: visitor.guardClauseViolations,
        isWidgetBuild: isWidgetBuild,
      ),
    );
  }

  bool _enclosingIsWidget(AstNode node) {
    var current = node.parent;
    while (current != null) {
      if (current is ClassDeclaration) {
        final superclass = current.extendsClause?.superclass.name.lexeme;
        final interfaces = current.implementsClause?.interfaces.map(
          (type) => type.name.lexeme,
        );
        const widgetBases = {
          'StatelessWidget',
          'StatefulWidget',
          'State',
          'ConsumerWidget',
          'ConsumerStatefulWidget',
          'ConsumerState',
        };
        return widgetBases.contains(superclass) ||
            (interfaces?.any(widgetBases.contains) ?? false);
      }
      current = current.parent;
    }
    return false;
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

/// Counts decision points, boolean-operator density, switch size, return
/// points, guard-clause violations and the deepest nesting of control flow and
/// closures inside one function body.
class _BodyMetrics extends RecursiveAstVisitor<void> {
  int decisions = 0;
  int maxDepth = 0;
  int _depth = 0;
  int booleanOps = 0;
  int maxSwitchCases = 0;
  int returnPoints = 0;
  int guardClauseViolations = 0;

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
    // Both rules describe the same defect for a node, so the short-circuit
    // keeps the count at one violation per `if`.
    if (_guardClauseViolation(node) || _nestedTailViolation(node)) {
      guardClauseViolations++;
    }
    final parent = node.parent;
    final isElseIf = parent is IfStatement && parent.elseStatement == node;
    if (isElseIf) {
      super.visitIfStatement(node);
    } else {
      _nested(() => super.visitIfStatement(node));
    }
  }

  @override
  void visitIfElement(IfElement node) {
    decisions++;
    final parent = node.parent;
    final isElseIf = parent is IfElement && parent.elseElement == node;
    if (isElseIf) {
      super.visitIfElement(node);
    } else {
      _nested(() => super.visitIfElement(node));
    }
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
    decisions += node.members.whereType<SwitchPatternCase>().length;
    final cases = node.members.where((member) => member is! SwitchDefault);
    maxSwitchCases = math.max(maxSwitchCases, cases.length);
    _nested(() => super.visitSwitchStatement(node));
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    final cases = node.cases
        .where((member) => member.guardedPattern.pattern is! WildcardPattern)
        .length;
    decisions += cases;
    maxSwitchCases = math.max(maxSwitchCases, cases);
    _nested(() => super.visitSwitchExpression(node));
  }

  @override
  void visitSwitchCase(SwitchCase node) {
    decisions++;
    super.visitSwitchCase(node);
  }

  @override
  void visitSwitchPatternCase(SwitchPatternCase node) {
    decisions++;
    super.visitSwitchPatternCase(node);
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
        node.operator.type.name == 'BAR_BAR' ||
        node.operator.type.name == 'QUESTION_QUESTION') {
      decisions++;
    }
    super.visitBinaryExpression(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (node.operator.type.name == 'QUESTION_QUESTION_EQ') {
      decisions++;
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    _nested(() => super.visitFunctionExpression(node));
  }

  @override
  void visitTryStatement(TryStatement node) {
    _nested(() => super.visitTryStatement(node));
  }

  /// Rule 1: an `if` that keeps an `else` branch which merely terminates
  /// (`return`/`break`/`continue`/`throw`) while the `then` branch nests
  /// control flow or holds several statements. Inverting the condition into an
  /// early exit removes one level of nesting.
  bool _guardClauseViolation(IfStatement node) {
    final elseStatement = node.elseStatement;
    if (elseStatement == null || elseStatement is IfStatement) {
      return false;
    }
    return _isTerminator(elseStatement) &&
        _hasNestedOrMultiple(node.thenStatement);
  }

  /// Rule 2: an `if` nested at depth >= 2 that is the last statement of its
  /// enclosing block and whose `then` branch still nests control flow. The tail
  /// of the parent block is buried inside the nested branch; inverting the
  /// condition into an early exit would flatten that tail back out.
  ///
  /// [_depth] is read before entering the branches, so it is the nesting depth
  /// of the `if` itself. An ancestor other than a [Block] (for example a loop
  /// body that is not braced, or an `else if` chain) is not counted, because
  /// there is no tail to flatten.
  bool _nestedTailViolation(IfStatement node) {
    if (_depth < 2) {
      return false;
    }
    final parent = node.parent;
    if (parent is! Block ||
        parent.statements.isEmpty ||
        !identical(parent.statements.last, node)) {
      return false;
    }
    return _containsNestedControl(node.thenStatement);
  }

  static bool _isTerminator(Statement statement) {
    final inner = statement is Block && statement.statements.length == 1
        ? statement.statements.first
        : statement;
    if (inner is ReturnStatement ||
        inner is BreakStatement ||
        inner is ContinueStatement) {
      return true;
    }
    return inner is ExpressionStatement && inner.expression is ThrowExpression;
  }

  static bool _hasNestedOrMultiple(Statement statement) {
    if (statement is Block) {
      if (statement.statements.length > 1) {
        return true;
      }
      if (statement.statements.isEmpty) {
        return false;
      }
      return _containsNestedControl(statement.statements.first);
    }
    return _containsNestedControl(statement);
  }

  static bool _containsNestedControl(AstNode node) {
    final visitor = _NestedControlVisitor();
    node.accept(visitor);
    return visitor.found;
  }

  static int _countReturns(FunctionBody? body) {
    if (body == null) {
      return 0;
    }
    final visitor = _ReturnVisitor();
    body.accept(visitor);
    return visitor.count;
  }

  static int _maxLogicalOperators(AstNode root) {
    final visitor = _LogicalOperatorVisitor();
    root.accept(visitor);
    return visitor.max;
  }
}

/// Finds the largest connected tree of `&&` / `||` / `??`.
class _LogicalOperatorVisitor extends RecursiveAstVisitor<void> {
  int max = 0;

  @override
  void visitBinaryExpression(BinaryExpression node) {
    if (_isLogical(node) && !_isLogicalChild(node)) {
      max = math.max(max, _countLogical(node));
    }
    super.visitBinaryExpression(node);
  }

  static bool _isLogical(BinaryExpression node) {
    final name = node.operator.type.name;
    return name == 'AMPERSAND_AMPERSAND' ||
        name == 'BAR_BAR' ||
        name == 'QUESTION_QUESTION';
  }

  static bool _isLogicalChild(BinaryExpression node) {
    var current = node.parent;
    while (current is ParenthesizedExpression) {
      current = current.parent;
    }
    return current is BinaryExpression && _isLogical(current);
  }

  static int _countLogical(Expression node) {
    if (node is ParenthesizedExpression) {
      return _countLogical(node.expression);
    }
    if (node is BinaryExpression && _isLogical(node)) {
      return 1 +
          _countLogical(node.leftOperand) +
          _countLogical(node.rightOperand);
    }
    return 0;
  }
}

class _ReturnVisitor extends RecursiveAstVisitor<void> {
  int count = 0;

  @override
  void visitReturnStatement(ReturnStatement node) {
    count++;
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A nested closure owns its own returns.
  }

  @override
  void visitFunctionDeclarationStatement(FunctionDeclarationStatement node) {
    // A nested function owns its own returns.
  }
}

class _NestedControlVisitor extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitIfStatement(IfStatement node) => found = true;

  @override
  void visitForStatement(ForStatement node) => found = true;

  @override
  void visitWhileStatement(WhileStatement node) => found = true;

  @override
  void visitDoStatement(DoStatement node) => found = true;

  @override
  void visitSwitchStatement(SwitchStatement node) => found = true;

  @override
  void visitTryStatement(TryStatement node) => found = true;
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
    if (opName == 'AMPERSAND_AMPERSAND' ||
        opName == 'BAR_BAR' ||
        opName == 'QUESTION_QUESTION') {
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
      if (name == 'AMPERSAND_AMPERSAND' ||
          name == 'BAR_BAR' ||
          name == 'QUESTION_QUESTION') {
        return name;
      }
    }
    return null;
  }
}
