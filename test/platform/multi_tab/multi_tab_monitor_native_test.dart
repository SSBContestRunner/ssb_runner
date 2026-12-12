import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/multi_tab/multi_tab_monitor_native.dart';

void main() {
  test('is a no-op that may run more than once at startup', () {
    expect(startMultiTabMonitor, returnsNormally);
    expect(startMultiTabMonitor, returnsNormally);
  });
}
