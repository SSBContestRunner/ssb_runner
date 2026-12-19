// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'exit_flow_test_case.dart' as case0;
import 'main_app_boot_test_case.dart' as case1;
import 'main_app_test_case.dart' as case2;
import 'window_geometry_test_case.dart' as case3;

void main() {
  group('exit_flow', case0.main);
  group('main_app_boot', case1.main);
  group('main_app', case2.main);
  group('window_geometry', case3.main);
}
