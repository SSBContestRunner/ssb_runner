import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_app/app_preferences_providers.dart';

import '../helpers/riverpod_test_harness.dart';

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}

class _ReadyBoot extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('appBootstrapProvider defaults to the production bundle', () {
    final container = createTestContainer();
    addTearDown(container.dispose);

    expect(container.read(appBootstrapProvider), isA<MainAppBootstrap>());
  });

  test('appSettingsProvider is unavailable until boot is ready', () async {
    final loading = createTestContainer();
    expect(() => loading.read(appSettingsProvider), throwsA(anything));
    expect(loading.read(appSettingsOrNullProvider), isNull);

    final settings = await _settings();
    final ready = createTestContainer(
      overrides: [appBootProvider.overrideWith(() => _ReadyBoot(settings))],
    );
    expect(ready.read(appSettingsProvider), same(settings));
    expect(ready.read(appSettingsOrNullProvider), same(settings));
  });

  test('language and theme providers mirror and persist settings', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [appSettingsOrNullProvider.overrideWithValue(settings)],
    );

    expect(container.read(appLanguageProvider), AppLanguage.auto);
    container.read(appLanguageProvider.notifier).language =
        AppLanguage.japanese;
    expect(settings.language, AppLanguage.japanese);
    expect(container.read(appLanguageProvider), AppLanguage.japanese);
    expect(
      container.read(appLanguageProvider.notifier).language,
      AppLanguage.japanese,
    );

    expect(container.read(appThemeModeProvider), ThemeMode.light);
    final theme = container.read(appThemeModeProvider.notifier)
      ..themeMode = ThemeMode.dark;
    expect(settings.themeMode, ThemeMode.dark);
    expect(theme.themeMode, ThemeMode.dark);
    theme.toggle();
    expect(settings.themeMode, ThemeMode.light);
    expect(container.read(appThemeModeProvider), ThemeMode.light);
  });

  test('settings notifier covers the remaining persisted writers', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [appSettingsProvider.overrideWithValue(settings)],
    );
    final notifier = container.read(settingsStateProvider.notifier)
      ..contestId = 'CQ-WW-SSB'
      ..stationCallsign = 'K1ABC'
      ..volume = 0.5
      ..verboseLogging = true
      ..audioPreflightLowVolumeWarning = false;

    final snapshot = container.read(settingsStateProvider);
    expect(snapshot.contestId, 'CQ-WW-SSB');
    expect(snapshot.stationCallsign, 'K1ABC');
    expect(snapshot.audioVolume, 0.5);
    expect(snapshot.verboseLogging, isTrue);
    expect(snapshot.audioPreflightLowVolumeWarning, isFalse);
    expect(notifier.contestId, 'CQ-WW-SSB');
    expect(notifier.stationCallsign, 'K1ABC');
    expect(notifier.volume, 0.5);
    expect(notifier.verboseLogging, isTrue);
    expect(notifier.audioPreflightLowVolumeWarning, isFalse);
    expect(notifier.language, settings.language);

    // Snapshot identity is the revision pair, so every persisted write is a
    // new value and comparing a snapshot with itself stays stable.
    expect(snapshot, snapshot);
    expect(snapshot.hashCode, snapshot.hashCode);
    final next = container.read(settingsStateProvider);
    expect(next, snapshot);
    notifier.stationCallsign = 'K1ABD';
    expect(container.read(settingsStateProvider), isNot(snapshot));
  });

  test('setDuration clamps and reports the truncation', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [appSettingsProvider.overrideWithValue(settings)],
    );
    final notifier = container.read(settingsStateProvider.notifier);

    final tooLong = notifier.setDuration(maxDurationInMinutesPerRun + 10);
    expect(tooLong.clamped, isTrue);
    expect(tooLong.value, maxDurationInMinutesPerRun);
    expect(settings.contestDuration, maxDurationInMinutesPerRun);

    final negative = notifier.setDuration(-5);
    expect(negative.clamped, isFalse);
    expect(negative.value, 0);
    expect(container.read(settingsStateProvider).contestDuration, 0);
  });

  test('input control bridge forwards stream events to the console', () async {
    final handler = ContestInputHandler();
    final container = createTestContainer(
      overrides: [contestInputHandlerProvider.overrideWithValue(handler)],
    );
    final seen = <int>[];
    final bridge = container.read(qsoInputControlProvider.notifier)
      ..callback = seen.add;
    expect(bridge.callback, isNotNull);

    handler.onSwitchCallsignAndExchange();
    await Future<void>.delayed(Duration.zero);

    expect(seen, [switchCallsignAndExchange]);
  });
}
