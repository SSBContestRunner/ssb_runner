// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'difficulty_domain_test_case.dart' as case0;
import 'difficulty_editing_test_case.dart' as case1;
import 'difficulty_integration_test_case.dart' as case2;
import 'ranked_run_summary_test_case.dart' as case3;
import 'ranking_generation_payload_test_case.dart' as case4;
import 'training_profile_test_case.dart' as case5;

void main() {
  group('difficulty_domain', case0.main);
  group('difficulty_editing', case1.main);
  group('difficulty_integration', case2.main);
  group('ranked_run_summary', case3.main);
  group('ranking_generation_payload', case4.main);
  group('training_profile', case5.main);
}
