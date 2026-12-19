// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'app_settings_persistence_test_case.dart' as case0;
import 'first_launch_setup_test_case.dart' as case1;
import 'pending_replay_test_case.dart' as case2;
import 'settings_readiness_test_case.dart' as case3;

void main() {
  group('app_settings_persistence', case0.main);
  group('first_launch_setup', case1.main);
  group('pending_replay', case2.main);
  group('settings_readiness', case3.main);
}
