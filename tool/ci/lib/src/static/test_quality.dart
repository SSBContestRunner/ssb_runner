import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';

/// Test-suite quality rules
/// (docs/design/quality_gates_strict.md §9).
class TestQualityPolicy {
  new({
    required this.minAssertionRatio,
    required this.requireAssertionPerTest,
    required this.logAssertionExemptions,
  });

  final double minAssertionRatio;
  final bool requireAssertionPerTest;
  final List<Glob> logAssertionExemptions;
}

/// Counts assertions and tests, checks per-test assertions, module coverage and
/// forbidden internal-log assertions.
StaticCheckResult checkTestQuality({
  required RepoIndex index,
  required List<Glob> scope,
  required TestQualityPolicy policy,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];
  var assertions = 0;
  var tests = 0;

  for (final file in index.files.values) {
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final visitor = _TestVisitor();
    file.unit.accept(visitor);
    assertions += visitor.assertions;
    tests += visitor.tests;

    if (policy.requireAssertionPerTest) {
      for (final offset in visitor.testsWithoutAssertion) {
        findings.add(
          StaticFinding(
            check: 'test-quality',
            file: file.path,
            line: file.lineOf(offset),
            message:
                'Test has no assertion. Add an `expect`/`assert` or delete it.',
          ),
        );
      }
    }

    if (!policy.logAssertionExemptions.any((glob) => glob.matches(file.path))) {
      final logVisitor = _LogAssertionVisitor();
      file.unit.accept(logVisitor);
      for (final offset in logVisitor.offsets) {
        findings.add(
          StaticFinding(
            check: 'test-quality',
            file: file.path,
            line: file.lineOf(offset),
            message:
                'Do not assert on internal log text outside '
                '`test/logging/**`. Assert observable behaviour instead.',
          ),
        );
      }
    }
  }

  final ratio = tests == 0 ? 0.0 : assertions / tests;
  if (tests > 0 && ratio < policy.minAssertionRatio) {
    findings.add(
      StaticFinding(
        check: 'test-quality',
        file: 'test',
        message:
            'Assertion ratio ${ratio.toStringAsFixed(2)} ($assertions/'
            '$tests) is below ${policy.minAssertionRatio}.',
      ),
    );
  }

  final testImports = <String>{};
  for (final file in index.files.values) {
    if (!file.path.startsWith('test/')) {
      continue;
    }
    for (final uri in file.importUris) {
      final resolved = index.resolve(file.path, uri);
      if (resolved != null && resolved.startsWith('lib/')) {
        testImports.add(_moduleOf(resolved));
      }
    }
  }
  final modules = <String>{
    for (final file in index.files.keys)
      if (file.startsWith('lib/') && file.endsWith('.dart'))
        if (_moduleOf(file) != 'lib/') _moduleOf(file),
  };
  for (final module in modules.toList()..sort()) {
    if (!testImports.contains(module)) {
      findings.add(
        StaticFinding(
          check: 'test-quality',
          file: module,
          message:
              'Module `$module` has no behavioural test importing it. Add a '
              'test under `test/`.',
        ),
      );
    }
  }

  notes.add(
    'Test quality: $tests tests, $assertions assertions, ratio '
    '${ratio.toStringAsFixed(2)}.',
  );

  return StaticCheckResult(
    name: 'Test quality',
    findings: findings,
    notes: notes,
    counts: {'tests': tests, 'assertions': assertions},
  );
}

String _moduleOf(String path) {
  if (!path.startsWith('lib/')) {
    return path;
  }
  final rest = path.substring(4);
  final slash = rest.indexOf('/');
  return slash == -1 ? 'lib/' : 'lib/${rest.substring(0, slash)}/';
}

class _TestVisitor extends RecursiveAstVisitor<void> {
  int tests = 0;
  int assertions = 0;
  final List<int> testsWithoutAssertion = <int>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (node.target == null && (name == 'test' || name == 'testWidgets')) {
      tests++;
      final body = node.argumentList.arguments.isEmpty
          ? null
          : node.argumentList.arguments.last;
      if (body is FunctionExpression) {
        final counter = _AssertionCounter();
        body.body.accept(counter);
        if (counter.count == 0) {
          testsWithoutAssertion.add(node.offset);
        }
      } else {
        testsWithoutAssertion.add(node.offset);
      }
    }
    if (name == 'expect' || name == 'expectLater') {
      assertions++;
    }
    if (name == 'assert') {
      assertions++;
    }
    super.visitMethodInvocation(node);
  }
}

class _AssertionCounter extends RecursiveAstVisitor<void> {
  int count = 0;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (name == 'expect' || name == 'expectLater' || name == 'assert') {
      count++;
      return;
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    count++;
  }
}

class _LogAssertionVisitor extends RecursiveAstVisitor<void> {
  final List<int> offsets = <int>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'expect' ||
        node.methodName.name == 'expectLater') {
      final text = node.toSource().toLowerCase();
      if (text.contains('logger') ||
          text.contains('applogger') ||
          text.contains('logrecord')) {
        offsets.add(node.offset);
      }
    }
    super.visitMethodInvocation(node);
  }
}
