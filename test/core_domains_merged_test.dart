// Grouped root test entry.
import 'package:flutter_test/flutter_test.dart';

import 'contest_definition_test_case.dart' as case0;
import 'dxcc/dxcc_domain_test_case.dart' as case1;
import 'dxcc_loader_test_case.dart' as case2;
import 'dxcc_manager_test_case.dart' as case3;
import 'packaging/packaging_contract_test_case.dart' as case4;
import 'replay_test_case.dart' as case5;
import 'score_manager_test_case.dart' as case6;
import 'state_machine/state_machine_test_case.dart' as case7;
import 'upper_case_formatter_test_case.dart' as case8;

void main() {
  group('contest_definition', case0.main);
  group('dxcc_domain', case1.main);
  group('dxcc_loader', case2.main);
  group('dxcc_manager', case3.main);
  group('packaging_contract', case4.main);
  group('replay', case5.main);
  group('score_manager', case6.main);
  group('state_machine', case7.main);
  group('upper_case_formatter', case8.main);
}
