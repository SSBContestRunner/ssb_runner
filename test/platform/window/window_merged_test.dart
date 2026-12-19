// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'window_geometry_test_case.dart' as case0;
import 'window_port_native_test_case.dart' as case1;
import 'window_visibility_test_case.dart' as case2;

void main() {
  group('window_geometry', case0.main);
  group('window_port_native', case1.main);
  group('window_visibility', case2.main);
}
