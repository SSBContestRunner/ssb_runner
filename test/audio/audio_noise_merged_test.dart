// Grouped audio test entry.
import 'package:flutter_test/flutter_test.dart';

import 'noise_bed_async_test_case.dart' as case0;
import 'noise_bed_prewarmer_test_case.dart' as case1;
import 'noise_bed_test_case.dart' as case2;
import 'pcm_waveform_test_case.dart' as case3;

void main() {
  group('noise_bed_async', case0.main);
  group('noise_bed_prewarmer', case1.main);
  group('noise_bed', case2.main);
  group('pcm_waveform', case3.main);
}
