// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'app_database_migration_test_case.dart' as case0;
import 'history_backup_test_case.dart' as case1;
import 'listening_review_stores_test_case.dart' as case2;

void main() {
  group('app_database_migration', case0.main);
  group('history_backup', case1.main);
  group('listening_review_stores', case2.main);
}
