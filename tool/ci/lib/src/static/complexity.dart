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
    required this.nesting,
    required this.lines,
  });

  final String file;
  final String name;
  final int line;
  final int cyclomatic;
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
    metrics.add(
      FunctionMetrics(
        file: file.path,
        name: name,
        line: file.lineOf(node.offset),
        cyclomatic: visitor.decisions + 1,
        nesting: visitor.maxDepth,
        lines: _effectiveLines(file.content, body),
      ),
    );
  }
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
