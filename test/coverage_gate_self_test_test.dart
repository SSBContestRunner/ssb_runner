import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/calculate_list_diff.dart';

void main() {
  group('coverageGateSelfTest', () {
    test('returns 0 for negative inputs', () {
      expect(coverageGateSelfTest(left: -1, right: 2), 0);
      expect(coverageGateSelfTest(left: 2, right: -1), 0);
    });

    test('sums the range below the bound and adds the right operand', () {
      expect(coverageGateSelfTest(left: 0, right: 5), 5);
      expect(coverageGateSelfTest(left: 4, right: 1), 7);
    });
  });
}
