// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'audio_bootstrap_native_test_case.dart' as case0;
import 'audio_monitor_ui_native_test_case.dart' as case1;
import 'web_audio_monitor_test_case.dart' as case2;

void main() {
  group('audio_bootstrap_native', case0.main);
  group('audio_monitor_ui_native', case1.main);
  group('web_audio_monitor', case2.main);
}
