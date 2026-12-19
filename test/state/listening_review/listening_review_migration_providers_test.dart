import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';

import '../../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late ProviderContainer container;
  late AppSettings settings;
  late SharedPreferencesWithCache prefs;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    settings = AppSettings(prefs: prefs);
    database = AppDatabase(NativeDatabase.memory());
    container = createTestContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        appSettingsProvider.overrideWithValue(settings),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  test('the default state is idle with no progress', () {
    final state = container.read(listeningReviewMigrationProvider);

    expect(state.phase, ListeningReviewMigrationPhase.idle);
    expect(state.fraction, 0);
    expect(state.isRunning, isFalse);
  });

  test('a finished migration short-circuits to done', () async {
    settings.listeningReviewMigrationCompleted = true;

    container.read(listeningReviewMigrationProvider.notifier).start();
    await pumpEventQueue();

    final state = container.read(listeningReviewMigrationProvider);
    expect(state.phase, ListeningReviewMigrationPhase.done);
    expect(state.fraction, 0);
  });

  test('starting twice does not import twice', () async {
    container.read(listeningReviewMigrationProvider.notifier)
      ..start()
      ..start();
    await pumpEventQueue();

    expect(
      container.read(listeningReviewMigrationProvider).phase,
      ListeningReviewMigrationPhase.done,
    );
  });

  test('progress is reported and the revision is bumped', () async {
    for (var index = 0; index < 12; index++) {
      await database
          .into(database.qsoTable)
          .insert(
            QsoTableCompanion.insert(
              utcInSeconds: 0,
              runId: 'run-$index',
              stationCallsign: 'MYCALL',
              callsign: 'A1AAA',
              callsignCorrect: 'A1AAA',
              exchange: '001',
              exchangeCorrect: '001',
            ),
          );
    }

    container.read(listeningReviewMigrationProvider.notifier).start();
    await pumpEventQueue();

    final state = container.read(listeningReviewMigrationProvider);
    expect(state.phase, ListeningReviewMigrationPhase.done);
    expect(state.total, 12);
    expect(state.processed, 12);
    expect(state.fraction, 1);
    expect(container.read(listeningReviewRevisionProvider), greaterThan(0));
    expect(
      await database.select(database.practiceRunTable).get(),
      hasLength(12),
    );
  });

  test(
    'a failing import ends in the failed phase and can be retried',
    () async {
      await prefs.setStringList('setting_session_history', const ['not json']);

      final notifier = container.read(listeningReviewMigrationProvider.notifier)
        ..start();
      await pumpEventQueue();

      expect(
        container.read(listeningReviewMigrationProvider).phase,
        ListeningReviewMigrationPhase.failed,
      );

      await prefs.setStringList('setting_session_history', const []);
      notifier.retry();
      await pumpEventQueue();

      expect(
        container.read(listeningReviewMigrationProvider).phase,
        ListeningReviewMigrationPhase.done,
      );
    },
  );
}
