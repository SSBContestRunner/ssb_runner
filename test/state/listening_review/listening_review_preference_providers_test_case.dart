import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/listening_review_preference_providers.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

import '../../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppSettings settings;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    settings = AppSettings(prefs: prefs);
  });

  test('the provider starts from the stored preference', () {
    settings.lastReplayContent = ReplayContent.callOnly;
    final container = createTestContainer(
      overrides: [appSettingsProvider.overrideWithValue(settings)],
    );
    addTearDown(container.dispose);

    expect(container.read(reviewReplayContentProvider), ReplayContent.callOnly);
  });

  test('selecting a content persists it and updates the state', () async {
    final container = createTestContainer(
      overrides: [appSettingsProvider.overrideWithValue(settings)],
    );
    addTearDown(container.dispose);

    container
        .read(reviewReplayContentProvider.notifier)
        .select(ReplayContent.exchangeOnly);

    expect(
      container.read(reviewReplayContentProvider),
      ReplayContent.exchangeOnly,
    );
    await pumpEventQueue();
    expect(settings.lastReplayContent, ReplayContent.exchangeOnly);
  });
}
