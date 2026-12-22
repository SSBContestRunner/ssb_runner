// Grouped leaderboard UI test entry.
// Includes the unconfigured-endpoint page, message and signed-out fallbacks.
import 'package:flutter_test/flutter_test.dart';

import 'leaderboard_account_tab_test_case.dart' as case0;
import 'leaderboard_board_tab_test_case.dart' as case1;
import 'leaderboard_dialogs_test_case.dart' as case2;
import 'leaderboard_entry_test_case.dart' as case3;
import 'leaderboard_lobby_view_test_case.dart' as case4;
import 'leaderboard_messages_test_case.dart' as case5;
import 'leaderboard_page_pop_test_case.dart' as case6;
import 'leaderboard_page_test_case.dart' as case7;
import 'leaderboard_recovery_dialog_test_case.dart' as case8;
import 'leaderboard_run_active_test_case.dart' as case9;
import 'leaderboard_run_progress_test_case.dart' as case10;
import 'leaderboard_run_result_test_case.dart' as case11;
import 'leaderboard_signed_out_view_test_case.dart' as case12;

void main() {
  group('leaderboard_account_tab', case0.main);
  group('leaderboard_board_tab', case1.main);
  group('leaderboard_dialogs', case2.main);
  group('leaderboard_entry', case3.main);
  group('leaderboard_lobby_view', case4.main);
  group('leaderboard_messages', case5.main);
  group('leaderboard_page_pop', case6.main);
  group('leaderboard_page', case7.main);
  group('leaderboard_recovery_dialog', case8.main);
  group('leaderboard_run_active', case9.main);
  group('leaderboard_run_progress', case10.main);
  group('leaderboard_run_result', case11.main);
  group('leaderboard_signed_out_view', case12.main);
}
