// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'update_discovery_selection_test_case.dart' as case0;
import 'update_download_install_test_case.dart' as case1;
import 'update_version_manifest_test_case.dart' as case2;

void main() {
  group('update_discovery_selection', case0.main);
  group('update_download_install', case1.main);
  group('update_version_manifest', case2.main);
}
