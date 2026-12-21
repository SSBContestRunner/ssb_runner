// Grouped training listening-review test entry.
import 'package:flutter_test/flutter_test.dart';

import 'listening_review_migration_service_test_case.dart' as case0;
import 'practice_run_filter_test_case.dart' as case1;
import 'practice_run_legacy_builder_test_case.dart' as case2;
import 'practice_run_models_test_case.dart' as case3;
import 'qso_replay_plan_test_case.dart' as case4;
import 'replay_content_test_case.dart' as case5;

void main() {
  group('listening_review_migration_service', case0.main);
  group('practice_run_filter', case1.main);
  group('practice_run_legacy_builder', case2.main);
  group('practice_run_models', case3.main);
  group('qso_replay_plan', case4.main);
  group('replay_content', case5.main);
}
