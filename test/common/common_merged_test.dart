// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'app_info_test_case.dart' as case0;
import 'callsign_parts_test_case.dart' as case1;
import 'dirs_test_case.dart' as case2;

void main() {
  group('app_info', case0.main);
  group('callsign_parts', case1.main);
  group('dirs', case2.main);
}
