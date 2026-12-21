// Grouped platform test entry.
import 'package:flutter_test/flutter_test.dart';

import 'crash_report_mode_test_case.dart' as case0;
import 'crash_verification_native_test_case.dart' as case1;

void main() {
  group('crash_report_mode', case0.main);
  group('crash_verification_native', case1.main);
}
