// Grouped listening-review state test entry.
import 'package:flutter_test/flutter_test.dart';

import 'listening_review_migration_providers_test_case.dart' as case0;
import 'listening_review_preference_providers_test_case.dart' as case1;
import 'live_question_mark_providers_test_case.dart' as case2;
import 'practice_run_providers_test_case.dart' as case3;
import 'qso_voice_replay_review_test_case.dart' as case4;
import 'qso_voice_replay_state_test_case.dart' as case5;

void main() {
  group('listening_review_migration_providers', case0.main);
  group('listening_review_preference_providers', case1.main);
  group('live_question_mark_providers', case2.main);
  group('practice_run_providers', case3.main);
  group('qso_voice_replay_review', case4.main);
  group('qso_voice_replay_state', case5.main);
}
