// Grouped platform test entry.
import 'package:flutter_test/flutter_test.dart';

import 'capabilities_test_case.dart' as case0;
import 'compute_pool_test_case.dart' as case1;
import 'diagnostics/boot_diagnostics_native_test_case.dart' as case2;
import 'environment/environment_native_test_case.dart' as case3;
import 'exit/exit_port_native_test_case.dart' as case4;
import 'input_isolation_test_case.dart' as case5;
import 'lifecycle/widgets_lifecycle_port_test_case.dart' as case6;
import 'navigation/external_link_native_test_case.dart' as case7;
import 'restart/restart_app_native_test_case.dart' as case8;
import 'update_host_actions_test_case.dart' as case9;
import 'update_platform_native_test_case.dart' as case10;
import 'update_transport_test_case.dart' as case11;

void main() {
  group('capabilities', case0.main);
  group('compute_pool', case1.main);
  group('boot_diagnostics_native', case2.main);
  group('environment_native', case3.main);
  group('exit_port_native', case4.main);
  group('input_isolation', case5.main);
  group('widgets_lifecycle_port', case6.main);
  group('external_link_native', case7.main);
  group('restart_app_native', case8.main);
  group('update_host_actions', case9.main);
  group('update_platform_native', case10.main);
  group('update_transport', case11.main);
}
