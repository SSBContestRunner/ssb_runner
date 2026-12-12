import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/audio/audio_output_probe.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui_native.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_page/audio_alert_toaster.dart';
import 'package:ssb_runner/ui/main_page/audio_status_badge.dart';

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
        probe: const UnsupportedAudioOutputProbe(),
        readEngine: () => const AudioEngineStatus(initialized: true),
        disabled: true,
      );
    };

    startAudioMonitor();
    expect(created.snapshot.value.disabled, isTrue);

    stopAudioMonitor();
    disposeAudioMonitor();
  });

  testWidgets(
    'wrapWithAudioMonitor, builders, and confirmRunAudioPreflight work together',
    (tester) async {
      debugMonitorFactory = () => AudioOutputMonitor(
        probe: const UnsupportedAudioOutputProbe(),
        readEngine: () => const AudioEngineStatus(initialized: true),
        disabled: true,
      );

      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);

      var preflightResult = false;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RepositoryProvider<AppSettings>.value(
            value: settings,
            child: wrapWithAudioMonitor(
              Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      buildAudioStatusBadge(),
                      ElevatedButton(
                        onPressed: () async {
                          preflightResult = await confirmRunAudioPreflight(
                            context,
                          );
                        },
                        child: const Text('Check'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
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
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await confirmRunAudioPreflight(context);
              },
              child: const Text('Run'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Run'));
      await tester.pump();
      expect(result, isTrue);
    },
  );
}
