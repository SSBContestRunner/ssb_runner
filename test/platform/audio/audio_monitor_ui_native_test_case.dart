import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/audio/audio_output_probe.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui_native.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/main_page/audio_alert_toaster.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_widgets.dart';
import 'package:ssb_runner/ui/main_page/audio_status_badge.dart';

import '../../helpers/riverpod_test_harness.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    resetAudioMonitorUiForTesting();
  });

  tearDown(resetAudioMonitorUiForTesting);

  test('startAudioMonitor, stopAudioMonitor, and disposeAudioMonitor manage shared monitor', () async {
    late AudioOutputMonitor created;
    debugMonitorFactory = () {
      return created = AudioOutputMonitor(
        sources: AudioMonitorSources(
          probe: const UnsupportedAudioOutputProbe(),
          readEngine: () => const AudioEngineStatus(initialized: true),
        ),
        disabled: true,
      );
    };

    startAudioMonitor();
    expect(created.snapshot.value.disabled, isTrue);
    expect(resolveAudioOutputMonitor(), same(created));

    stopAudioMonitor();
    disposeAudioMonitor();
  });

  testWidgets(
    'buildAudioStatusBadge, buildAudioAlertToaster, and confirmRunAudioPreflight work together',
    (tester) async {
      debugMonitorFactory = () => AudioOutputMonitor(
        sources: AudioMonitorSources(
          probe: const UnsupportedAudioOutputProbe(),
          readEngine: () => const AudioEngineStatus(initialized: true),
        ),
        disabled: true,
      );

      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);

      var preflightResult = false;
      await pumpScopedApp(
        tester,
        Scaffold(
          body: Column(
            children: [
              buildAudioStatusBadge(),
              Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () async {
                    preflightResult = await confirmRunAudioPreflight(
                      context,
                      ref,
                    );
                  },
                  child: const Text('Check'),
                ),
              ),
            ],
          ),
        ),
        overrides: [appSettingsProvider.overrideWithValue(settings)],
      );

      expect(find.byType(AudioStatusBadge), findsOneWidget);
      expect(buildAudioAlertToaster(), isA<AudioAlertToaster>());

      await tester.tap(find.text('Check'));
      await tester.pump();
      expect(preflightResult, isTrue);
    },
  );

  testWidgets(
    'confirmRunAudioPreflight returns true when no monitor is provided',
    (tester) async {
      var result = false;
      await pumpScopedApp(
        tester,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => ElevatedButton(
              onPressed: () async {
                result = await confirmRunAudioPreflight(context, ref);
              },
              child: const Text('Run'),
            ),
          ),
        ),
        overrides: [audioOutputMonitorProvider.overrideWithValue(null)],
      );

      await tester.tap(find.text('Run'));
      await tester.pump();
      expect(result, isTrue);
    },
  );

  testWidgets('disabling the low-volume warning clears the setting', (
    tester,
  ) async {
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs)
      ..audioPreflightLowVolumeWarning = true;
    final monitor = AudioOutputMonitor(
      sources: AudioMonitorSources(
        probe: const UnsupportedAudioOutputProbe(),
        readEngine: () => const AudioEngineStatus(initialized: true),
      ),
      disabled: true,
    );
    addTearDown(monitor.dispose);
    monitor.snapshot.value = const AudioMonitorSnapshot(
      output: AudioOutputStatus(volume: 0.05),
      reason: AudioAlertReason.low,
    );

    var result = false;
    await pumpScopedApp(
      tester,
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) => ElevatedButton(
            onPressed: () async {
              result = await confirmRunAudioPreflight(context, ref);
            },
            child: const Text('Run'),
          ),
        ),
      ),
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        audioOutputMonitorProvider.overrideWithValue(monitor),
      ],
    );

    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Don't warn about low volume"));
    await tester.pump();
    await tester.tap(find.text('Start anyway'));
    await tester.pumpAndSettle();

    expect(result, isTrue);
    expect(settings.audioPreflightLowVolumeWarning, isFalse);
  });
}
