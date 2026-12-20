// Grouped state test entry.
import 'package:flutter_test/flutter_test.dart';

import 'app_process_bootstrap_test_case.dart' as case0;
import 'app_state_providers_extra_test_case.dart' as case1;
import 'qso_log_providers_test_case.dart' as case2;
import 'qso_record_list_provider_test_case.dart' as case3;
import 'qso_voice_replay_paths_test_case.dart' as case4;
import 'settings_providers_actions_test_case.dart' as case5;
import 'settings_providers_test_case.dart' as case6;
import 'update_controller_test_case.dart' as case7;

void main() {
  group('app_process_bootstrap', case0.main);
  group('app_state_providers_extra', case1.main);
  group('qso_log_providers', case2.main);
  group('qso_record_list_provider', case3.main);
  group('qso_voice_replay_paths', case4.main);
  group('settings_providers_actions', case5.main);
  group('settings_providers', case6.main);
  group('update_controller', case7.main);
}
