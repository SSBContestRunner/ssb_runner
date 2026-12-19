// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'single_instance_native_test_case.dart' as case0;
import 'single_instance_state_test_case.dart' as case1;

void main() {
  group('single_instance_native', case0.main);
  group('single_instance_state', case1.main);
}
