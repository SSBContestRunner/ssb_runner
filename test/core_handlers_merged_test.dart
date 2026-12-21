// Grouped root test entry.
import 'package:flutter_test/flutter_test.dart';

import 'contest_challenge_flow_test_case.dart' as case0;
import 'contest_state_change_handler_test_case.dart' as case1;
import 'error_handling_test_case.dart' as case2;
import 'function_keys_test_case.dart' as case3;
import 'key_event_handler_test_case.dart' as case4;
import 'single_call_run_state_machine_test_case.dart' as case5;

void main() {
  group('contest_challenge_flow', case0.main);
  group('contest_state_change_handler', case1.main);
  group('error_handling', case2.main);
  group('function_keys', case3.main);
  group('key_event_handler', case4.main);
  group('single_call_run_state_machine', case5.main);
}
