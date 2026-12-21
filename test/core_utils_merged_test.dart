// Grouped root test entry.
import 'package:flutter_test/flutter_test.dart';

import 'accent_policy_test_case.dart' as case0;
import 'calculate_list_diff_test_case.dart' as case1;
import 'call_prefix_extraction_test_case.dart' as case2;
import 'callsign/callsign_loader_test_case.dart' as case3;
import 'contest_input_handler_test_case.dart' as case4;
import 'contest_type/contest_type_domain_test_case.dart' as case5;
import 'pending_challenge_test_case.dart' as case6;
import 'pileup_matcher_test_case.dart' as case7;
import 'run_plan_resolver_test_case.dart' as case8;
import 'session_random_test_case.dart' as case9;
import 'station_exchange_test_case.dart' as case10;
import 'training_platform_test_case.dart' as case11;

void main() {
  group('accent_policy', case0.main);
  group('calculate_list_diff', case1.main);
  group('call_prefix_extraction', case2.main);
  group('callsign_loader', case3.main);
  group('contest_input_handler', case4.main);
  group('contest_type_domain', case5.main);
  group('pending_challenge', case6.main);
  group('pileup_matcher', case7.main);
  group('run_plan_resolver', case8.main);
  group('session_random', case9.main);
  group('station_exchange', case10.main);
  group('training_platform', case11.main);
}
