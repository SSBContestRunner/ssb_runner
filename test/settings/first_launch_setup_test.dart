import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/first_launch_setup.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('a fresh install shows the setup dialog', () async {
    final settings = await _settings();

    expect(settings.firstLaunchSetupDismissed, isFalse);
    expect(settings.stationCallsign, isEmpty);
    expect(settings.contestDuration, 0);
    expect(shouldShowFirstLaunchSetup(settings), isTrue);
  });

  test('a callsign without a duration still shows the dialog', () async {
    final settings = await _settings();
    settings.stationCallsign = 'BI1QJQ';

    expect(shouldShowFirstLaunchSetup(settings), isTrue);
  });

  test('a duration without a callsign still shows the dialog', () async {
    final settings = await _settings();
    settings.contestDuration = 15;

    expect(shouldShowFirstLaunchSetup(settings), isTrue);
  });

  test('an upgraded user with both values skips silently', () async {
    final settings = await _settings()
      ..stationCallsign = 'BI1QJQ'
      ..contestDuration = 30;

    expect(settings.firstLaunchSetupDismissed, isFalse);
    expect(shouldShowFirstLaunchSetup(settings), isFalse);
  });

  test('a completed setup does not show again after restart', () async {
    final prefs = await _prefs();
    final first = AppSettings(prefs: prefs)
      ..stationCallsign = 'BI1QJQ'
      ..contestDuration = 15
      ..firstLaunchSetupDismissed = true;

    expect(first.firstLaunchSetupDismissed, isTrue);

    final restarted = AppSettings(prefs: prefs);
    expect(restarted.stationCallsign, 'BI1QJQ');
    expect(restarted.contestDuration, 15);
    expect(shouldShowFirstLaunchSetup(restarted), isFalse);
  });

  test('a skipped setup does not show again after restart', () async {
    final prefs = await _prefs();
    AppSettings(prefs: prefs).firstLaunchSetupDismissed = true;

    final restarted = AppSettings(prefs: prefs);
    expect(restarted.stationCallsign, isEmpty);
    expect(restarted.contestDuration, 0);
    expect(shouldShowFirstLaunchSetup(restarted), isFalse);
  });

  test(
    'clearing the callsign after setup does not reopen the dialog',
    () async {
      final prefs = await _prefs();
      final first = AppSettings(prefs: prefs)
        ..stationCallsign = 'BI1QJQ'
        ..contestDuration = 15
        ..firstLaunchSetupDismissed = true;

      final restarted = AppSettings(prefs: prefs)..stationCallsign = '';
      expect(first.firstLaunchSetupDismissed, isTrue);
      expect(restarted.contestDuration, 15);
      expect(shouldShowFirstLaunchSetup(restarted), isFalse);
    },
  );
}

Future<SharedPreferencesWithCache> _prefs() =>
    SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );

Future<AppSettings> _settings() async => AppSettings(prefs: await _prefs());
