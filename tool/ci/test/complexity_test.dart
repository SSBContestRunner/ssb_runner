import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('complexity', () {
    test('counts positional and named parameters', () async {
      final index = await indexFor({
        'lib/a.dart': '''
void many(int a, int b, int c, int d, int e) {}
void wide({int a = 0, int b = 0, int c = 0, int d = 0, int e = 0}) {}
''',
      });
      final policy = strictPolicy();
      expect(metricsOf(index, 'lib/a.dart', 'many', policy).params, 5);
      expect(metricsOf(index, 'lib/a.dart', 'wide', policy).params, 5);
    });

    test('counts ?? and ??= as decisions', () async {
      final index = await indexFor({
        'lib/a.dart': '''
int f(int? a, int? b) {
  var value = a ?? b;
  value ??= 1;
  return value;
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.cyclomatic, greaterThanOrEqualTo(3));
    });

    test('else-if does not add nesting depth', () async {
      final index = await indexFor({
        'lib/a.dart': '''
void f(int a, int b) {
  if (a > 0) {
    a++;
  } else if (b > 0) {
    b++;
  } else {
    a++;
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.nesting, 1);
    });

    test('switch counts cases but nests once', () async {
      final index = await indexFor({
        'lib/a.dart': '''
int f(int x) {
  switch (x) {
    case 1:
      return 1;
    case 2:
      return 2;
    default:
      return 0;
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.switchCases, 2);
      expect(metrics.nesting, 1);
    });

    test('return points skip nested closures', () async {
      final index = await indexFor({
        'lib/a.dart': '''
int f(int x) {
  final g = () {
    if (x > 0) {
      return 1;
    }
    return 2;
  };
  return g() + x;
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.returnPoints, 1);
    });

    test('finds the largest boolean operator tree', () async {
      final index = await indexFor({
        'lib/a.dart': '''
bool f(bool a, bool b, bool c, bool d, bool e) =>
    a && b || (c && d && e);
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.booleanOps, 4);
    });

    test('flags an if/else that should early-return', () async {
      final index = await indexFor({
        'lib/a.dart': '''
int f(bool flag) {
  if (flag) {
    final value = 1;
    return value;
  } else {
    return 0;
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.guardClauseViolations, greaterThan(0));
    });

    test('flags a nested tail if that buries control flow', () async {
      final index = await indexFor({
        'lib/a.dart': '''
void f(int n) {
  for (var i = 0; i < n; i++) {
    if (i > 1) {
      if (i > 2) {
        if (i > 3) {
          n--;
        }
      }
    }
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.guardClauseViolations, greaterThan(0));
    });

    test('ignores a nested tail if followed by another statement', () async {
      final index = await indexFor({
        'lib/a.dart': '''
void f(int n) {
  for (var i = 0; i < n; i++) {
    if (i > 1) {
      if (i > 2) {
        if (i > 3) {
          n--;
        }
      }
      n--;
    }
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.guardClauseViolations, 0);
    });

    test('ignores a top-level if at the end of the body', () async {
      final index = await indexFor({
        'lib/a.dart': '''
void f(bool flag) {
  if (flag) {
    for (var i = 0; i < 2; i++) {
      i--;
    }
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.guardClauseViolations, 0);
    });

    test('ignores a nested tail if without nested control flow', () async {
      final index = await indexFor({
        'lib/a.dart': '''
void f(int n) {
  for (var i = 0; i < n; i++) {
    if (i > 1) {
      if (i > 2) {
        n--;
      }
    }
  }
}
''',
      });
      final metrics = metricsOf(index, 'lib/a.dart', 'f', strictPolicy());
      expect(metrics.guardClauseViolations, 0);
    });

    test('flags a stale baseline entry that is under its ceiling', () async {
      final index = await indexFor({'lib/a.dart': 'int f() => 1;\n'});
      final result = checkComplexity(
        index: index,
        scope: [Glob('**')],
        policy: strictPolicy(
          baseline: {
            'lib/a.dart|f': FunctionLimit(
              file: 'lib/a.dart',
              name: 'f',
              cyclomatic: 5,
              nesting: 1,
              lines: 5,
            ),
          },
        ),
        onMeasured: (_) {},
      );
      expect(result.passed, isFalse);
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('Stale `baseline` entry'),
      );
    });

    test('flags a baseline entry for a deleted function', () async {
      final index = await indexFor({'lib/a.dart': 'int f() => 1;\n'});
      final result = checkComplexity(
        index: index,
        scope: [Glob('**')],
        policy: strictPolicy(
          baseline: {
            'lib/a.dart|gone': FunctionLimit(
              file: 'lib/a.dart',
              name: 'gone',
              cyclomatic: 5,
              nesting: 1,
              lines: 5,
            ),
          },
        ),
        onMeasured: (_) {},
      );
      expect(result.passed, isFalse);
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('no such function any more'),
      );
    });

    test('Widget build keeps the 80-line limit', () async {
      final index = await indexFor({
        'lib/a.dart': '''
class Box extends StatelessWidget {
  const Box({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox();
  }
}
''',
      });
      final metrics = metricsOf(
        index,
        'lib/a.dart',
        'Box.build',
        strictPolicy(),
      );
      expect(metrics.isWidgetBuild, isTrue);
    });
  });
}
