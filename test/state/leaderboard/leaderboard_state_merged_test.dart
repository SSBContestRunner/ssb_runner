// Grouped test entry: one loader cost for small suites that share a fixture.
// Includes the unconfigured-endpoint fail-closed parsing and controller cases.
import 'package:flutter_test/flutter_test.dart';

import 'leaderboard_account_controller_test_case.dart' as case0;
import 'leaderboard_api_client_test_case.dart' as case1;
import 'leaderboard_audio_adapter_test_case.dart' as case2;
import 'leaderboard_audio_builder_test_case.dart' as case3;
import 'leaderboard_board_controller_test_case.dart' as case4;
import 'leaderboard_composition_ports_test_case.dart' as case5;
import 'leaderboard_infrastructure_test_case.dart' as case6;
import 'leaderboard_run_controller_test_case.dart' as case7;
import 'ranked_helpers_test_case.dart' as case8;

void main() {
  group('leaderboard_account_controller', case0.main);
  group('leaderboard_api_client', case1.main);
  group('leaderboard_audio_adapter', case2.main);
  group('leaderboard_audio_builder', case3.main);
  group('leaderboard_board_controller', case4.main);
  group('leaderboard_composition_ports', case5.main);
  group('leaderboard_infrastructure', case6.main);
  group('leaderboard_run_controller', case7.main);
  group('ranked_helpers', case8.main);
}
