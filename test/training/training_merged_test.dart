// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'ranked_run_summary_test_case.dart' as case0;
import 'ranking_generation_payload_test_case.dart' as case1;
import 'training_profile_test_case.dart' as case2;

void main() {
  group('ranked_run_summary', case0.main);
  group('ranking_generation_payload', case1.main);
  group('training_profile', case2.main);
}
