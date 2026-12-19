// Grouped test entry: one loader cost for small suites that share a fixture.
import 'package:flutter_test/flutter_test.dart';

import 'app_l10n_test_case.dart' as case0;
import 'domain_l10n_test_case.dart' as case1;
import 'guidance_strings_test_case.dart' as case2;
import 'locale_resolution_test_case.dart' as case3;

void main() {
  group('app_l10n', case0.main);
  group('domain_l10n', case1.main);
  group('guidance_strings', case2.main);
  group('locale_resolution', case3.main);
}
