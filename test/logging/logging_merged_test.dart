// Grouped logging test entry.
import 'package:flutter_test/flutter_test.dart';

import '../app_logger_buffer_test_case.dart' as case0;
import 'app_log_printer_test_case.dart' as case1;
import 'app_logger_test_case.dart' as case2;
import 'boot_beat_test_case.dart' as case3;
import 'boot_trace_reader_test_case.dart' as case4;
import 'boot_trace_test_case.dart' as case5;
import 'crash_issue_reporter_test_case.dart' as case6;
import 'log_export_test_case.dart' as case7;
import 'log_paths_test_case.dart' as case8;
import 'redaction_test_case.dart' as case9;

void main() {
  group('app_logger_buffer', case0.main);
  group('app_log_printer', case1.main);
  group('app_logger', case2.main);
  group('boot_beat', case3.main);
  group('boot_trace_reader', case4.main);
  group('boot_trace', case5.main);
  group('crash_issue_reporter', case6.main);
  group('log_export', case7.main);
  group('log_paths', case8.main);
  group('redaction', case9.main);
}
