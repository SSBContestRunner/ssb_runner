// Grouped audio test entry.
import 'package:flutter_test/flutter_test.dart';

import 'accent_fallback_test_case.dart' as case0;
import 'audio_alert_snapshot_test_case.dart' as case1;
import 'audio_alert_state_test_case.dart' as case2;
import 'audio_check_service_engine_test_case.dart' as case3;
import 'audio_check_service_test_case.dart' as case4;
import 'audio_effects_test_case.dart' as case5;
import 'audio_engine_test_case.dart' as case6;
import 'audio_init_tracker_test_case.dart' as case7;
import 'calibration_presets_test_case.dart' as case8;
import 'pcm_level_async_test_case.dart' as case9;
import 'pcm_level_test_case.dart' as case10;
import 'pcm_wav_codec_test_case.dart' as case11;
import 'pileup_and_if_filter_branches_test_case.dart' as case12;
import 'pileup_mix_test_case.dart' as case13;
import 'pileup_timing_test_case.dart' as case14;
import 'qso_voice_replay_test_case.dart' as case15;
import 'replay_and_prewarmer_state_test_case.dart' as case16;
import 'snr_calibration_test_case.dart' as case17;
import 'ssb_baseband_agc_test_case.dart' as case18;
import 'ssb_frequency_shift_test_case.dart' as case19;
import 'ssb_passband_biquad_test_case.dart' as case20;
import 'ssb_sim_config_json_test_case.dart' as case21;

void main() {
  group('accent_fallback', case0.main);
  group('audio_alert_snapshot', case1.main);
  group('audio_alert_state', case2.main);
  group('audio_check_service_engine', case3.main);
  group('audio_check_service', case4.main);
  group('audio_effects', case5.main);
  group('audio_engine', case6.main);
  group('audio_init_tracker', case7.main);
  group('calibration_presets', case8.main);
  group('pcm_level_async', case9.main);
  group('pcm_level', case10.main);
  group('pcm_wav_codec', case11.main);
  group('pileup_and_if_filter_branches', case12.main);
  group('pileup_mix', case13.main);
  group('pileup_timing', case14.main);
  group('qso_voice_replay', case15.main);
  group('replay_and_prewarmer_state', case16.main);
  group('snr_calibration', case17.main);
  group('ssb_baseband_agc', case18.main);
  group('ssb_frequency_shift', case19.main);
  group('ssb_passband_biquad', case20.main);
  group('ssb_sim_config_json', case21.main);
}
