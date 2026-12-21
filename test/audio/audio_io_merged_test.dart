// Grouped audio test entry.
import 'package:flutter_test/flutter_test.dart';

import 'package:ssb_runner/audio/audio_loader.dart';

import 'audio_loader_paths_test_case.dart' as case0;
import 'audio_loader_warmup_test_case.dart' as case1;
import 'audio_output_monitor_diagnostics_test_case.dart' as case2;
import 'audio_output_monitor_test_case.dart' as case3;
import 'audio_output_probe_test_case.dart' as case4;
import 'audio_player_bed_lifecycle_test_case.dart' as case5;
import 'audio_player_test_case.dart' as case6;
import 'audio_warmup_lifecycle_test_case.dart' as case11;
import 'channel_sim/channel_sim_test_case.dart' as case7;
import 'disabled_audio_session_start_test_case.dart' as case8;
import 'mp3_to_pcm_test_case.dart' as case9;
import 'payload_to_audio_paths_test_case.dart' as case10;

void main() {
  tearDown(() {
    expect(AudioLoader.debugActiveWarmUpCount, 0);
  });

  group('audio_loader_paths', case0.main);
  group('audio_loader_warmup', case1.main);
  group('audio_output_monitor_diagnostics', case2.main);
  group('audio_output_monitor', case3.main);
  group('audio_output_probe', case4.main);
  group('audio_player_bed_lifecycle', case5.main);
  group('audio_player', case6.main);
  group('channel_sim', case7.main);
  group('disabled_audio_session_start', case8.main);
  group('mp3_to_pcm', case9.main);
  group('payload_to_audio_paths', case10.main);
  group('audio_warmup_lifecycle', case11.main);
}
