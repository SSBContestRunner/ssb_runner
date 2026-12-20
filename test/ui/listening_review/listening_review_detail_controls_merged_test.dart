// Grouped listening-review UI test entry.
import 'package:flutter_test/flutter_test.dart';

import 'detail_controls_bar_test_case.dart' as case0;
import 'detail_qso_table_test_case.dart' as case1;
import 'listening_review_format_test_case.dart' as case2;
import 'replay_player_bar_test_case.dart' as case3;

void main() {
  group('detail_controls_bar', case0.main);
  group('detail_qso_table', case1.main);
  group('listening_review_format', case2.main);
  group('replay_player_bar', case3.main);
}
