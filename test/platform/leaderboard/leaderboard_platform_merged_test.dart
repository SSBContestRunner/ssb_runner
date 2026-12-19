// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'credential_file_ports_test_case.dart' as case0;
import 'credential_store_native_test_case.dart' as case1;
import 'io_leaderboard_http_client_test_case.dart' as case2;
import 'leaderboard_credentials_test_case.dart' as case3;
import 'leaderboard_http_test_case.dart' as case4;
import 'leaderboard_process_test_case.dart' as case5;

void main() {
  group('credential_file_ports', case0.main);
  group('credential_store_native', case1.main);
  group('io_leaderboard_http_client', case2.main);
  group('leaderboard_credentials', case3.main);
  group('leaderboard_http', case4.main);
  group('leaderboard_process', case5.main);
}
