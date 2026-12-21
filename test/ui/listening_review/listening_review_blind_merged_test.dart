// Grouped listening-review UI test entry.
import 'package:flutter_test/flutter_test.dart';

import 'blind_review_page_test_case.dart' as case0;
import 'listening_review_routes_test_case.dart' as case1;
import 'qso_mark_failure_toaster_test_case.dart' as case2;
import 'qso_mark_star_button_test_case.dart' as case3;

void main() {
  group('blind_review_page', case0.main);
  group('listening_review_routes', case1.main);
  group('qso_mark_failure_toaster', case2.main);
  group('qso_mark_star_button', case3.main);
}
