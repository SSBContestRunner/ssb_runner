// Grouped contest_run test entry.
import 'package:flutter_test/flutter_test.dart';

import 'contest_answer_generator_test_case.dart' as case0;
import 'contest_manager_test_case.dart' as case1;
import 'contest_operation_event_handler_test_case.dart' as case2;
import 'contest_run_keyboard_test_case.dart' as case3;
import 'contest_timer_test_case.dart' as case4;
import 'pileup_matcher_edges_test_case.dart' as case5;
import 'qso_duplicates_test_case.dart' as case6;
import 'ranked_journal_test_case.dart' as case7;
import 'ranked_precheck_test_case.dart' as case8;
import 'ranked_ticket_test_case.dart' as case9;
import 'run_plan_test_case.dart' as case10;
import 'score_data_test_case.dart' as case11;
import 'search_and_pounce_state_machine_edges_test_case.dart' as case12;
import 'single_call_run_state_machine_edges_test_case.dart' as case13;

void main() {
  group('contest_answer_generator', case0.main);
  group('contest_manager', case1.main);
  group('contest_operation_event_handler', case2.main);
  group('contest_run_keyboard', case3.main);
  group('contest_timer', case4.main);
  group('pileup_matcher_edges', case5.main);
  group('qso_duplicates', case6.main);
  group('ranked_journal', case7.main);
  group('ranked_precheck', case8.main);
  group('ranked_ticket', case9.main);
  group('run_plan', case10.main);
  group('score_data', case11.main);
  group('search_and_pounce_state_machine_edges', case12.main);
  group('single_call_run_state_machine_edges', case13.main);
}
