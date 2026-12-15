import 'package:ssb_ci/src/static/aggregates.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:test/test.dart';

import 'support.dart';

FunctionMetrics _metric({
  required int cyclomatic,
  int cognitive = 0,
  String file = 'lib/a.dart',
}) => FunctionMetrics(
  file: file,
  name: 'f',
  line: 1,
  cyclomatic: cyclomatic,
  cognitive: cognitive,
  nesting: 1,
  lines: 5,
  params: 1,
  booleanOps: 0,
  switchCases: 0,
  returnPoints: 1,
  guardClauseViolations: 0,
  isWidgetBuild: false,
);

void main() {
  final policy = AggregatePolicy(
    maxAvgCyclomatic: 2.5,
    maxP95Cyclomatic: 6,
    maxP99Cyclomatic: 10,
    maxAvgCognitive: 3,
    maxModuleAvgCyclomatic: 3,
  );

  group('aggregates', () {
    test('passes when every ceiling is respected', () {
      final result = checkAggregates(
        functions: [
          _metric(cyclomatic: 1),
          _metric(cyclomatic: 2),
          _metric(cyclomatic: 3),
        ],
        policy: policy,
        perFunctionPolicy: strictPolicy(),
      );
      expect(result.passed, isTrue);
    });

    test('fails when p95 and module averages exceed the ceilings', () {
      final result = checkAggregates(
        functions: [
          for (var index = 0; index < 10; index++)
            _metric(cyclomatic: index < 9 ? 1 : 12),
        ],
        policy: policy,
      );
      expect(result.passed, isFalse);
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('P95'),
      );
    });

    test('fails when any function exceeds the per-function ceilings', () {
      final result = checkAggregates(
        functions: [_metric(cyclomatic: 12)],
        policy: policy,
        perFunctionPolicy: strictPolicy(),
      );
      expect(result.passed, isFalse);
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('exceed the per-function ceilings'),
      );
    });

    test('fails when the complexity ledger is not empty', () {
      final result = checkAggregates(
        functions: [_metric(cyclomatic: 1)],
        policy: policy,
        perFunctionPolicy: strictPolicy(),
        ledgerEntries: 1,
      );
      expect(result.passed, isFalse);
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('Complexity ledger has 1 entry'),
      );
    });
  });
}
