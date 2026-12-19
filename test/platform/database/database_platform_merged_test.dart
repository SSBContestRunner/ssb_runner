// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'database_bootstrap_native_test_case.dart' as case0;
import 'database_connection_native_test_case.dart' as case1;
import 'database_health_native_test_case.dart' as case2;
import 'database_info_test_case.dart' as case3;
import 'database_status_test_case.dart' as case4;

void main() {
  group('database_bootstrap_native', case0.main);
  group('database_connection_native', case1.main);
  group('database_health_native', case2.main);
  group('database_info', case3.main);
  group('database_status', case4.main);
}
