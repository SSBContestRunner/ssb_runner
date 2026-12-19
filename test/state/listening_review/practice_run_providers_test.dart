import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_list_store.dart';
import 'package:ssb_runner/db/practice_run_mark_store.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_detail_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_meta_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/practice_run_settings_history_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../../ui/qso_voice_replay_fakes.dart';

final int _startedAt = DateTime.utc(2026, 11, 10).millisecondsSinceEpoch;

TrainingRunReview _review(String runId) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: const TrainingSession(
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'run',
      difficultyId: 'standard',
    ),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
    ),
    start: TrainingRunStart(
      runId: runId,
      startedAt: DateTime.utc(2026, 11, 10, 10),
    ),
  ),
  tally: const TrainingRunTally(
    score: TrainingRunScore(score: 0, qsoCount: 2, correctCount: 1),
    errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 11, 10, 11)),
);

Future<void> _insertRun(
  AppDatabase database, {
  required String runId,
  String? reviewJson,
  int total = 0,
  int marked = 0,
  int? startedAtUtc,
}) async {
  await database
      .into(database.practiceRunTable)
      .insertOnConflictUpdate(
        PracticeRunTableCompanion.insert(
          runId: runId,
          startedAtUtc: Value(startedAtUtc ?? _startedAt),
          reviewJson: Value(reviewJson),
          summarySource: 'review',
          totalRecordCount: Value(total),
          markedRecordCount: Value(marked),
        ),
      );
}

Future<void> _insertQso(AppDatabase database, {required String runId}) async {
  await database
      .into(database.qsoTable)
      .insert(
        QsoTableCompanion.insert(
          utcInSeconds: 0,
          runId: runId,
          stationCallsign: 'MYCALL',
          callsign: 'A1AAA',
          callsignCorrect: 'A1AAA',
          exchange: '001',
          exchangeCorrect: '001',
        ),
      );
}

class _FakeMarkStore extends PracticeRunMarkStore {
  new(this._behaviour) : super(neverOpenedDatabase);

  final Future<bool> Function() _behaviour;
  int calls = 0;

  @override
  Future<bool> setMarked({
    required String runId,
    required int qsoId,
    required bool marked,
  }) {
    calls++;
    return _behaviour();
  }
}

class _FakeListStore extends PracticeRunListStore {
  new(this._behaviour) : super(neverOpenedDatabase);

  final Future<PracticeRunPage> Function(PracticeRunFilter filter, int page)
  _behaviour;
  int pages = 0;

  @override
  Future<PracticeRunPage> queryPage(
    PracticeRunFilter filter, {
    PracticeRunCursor? cursor,
    int limit = 50,
  }) => _behaviour(filter, pages++);

  @override
  Future<int> countAll() async => 3;

  @override
  Future<int> countMatching(PracticeRunFilter filter) async => 2;
}

PracticeRunSummary _summary(String runId) => PracticeRunSummary(
  runId: runId,
  schedule: const PracticeRunSchedule(),
  setup: const PracticeRunSetup(contest: PracticeRunContest()),
  counts: const PracticeRunCounts(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    database = AppDatabase(NativeDatabase.memory());
    container = createTestContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  group('store providers', () {
    test('every store is bound to the app database', () {
      expect(
        container.read(practiceRunListStoreProvider).database,
        same(database),
      );
      expect(
        container.read(practiceRunDetailStoreProvider).database,
        same(database),
      );
      expect(
        container.read(practiceRunWriteStoreProvider).database,
        same(database),
      );
      expect(
        container.read(practiceRunMarkStoreProvider).database,
        same(database),
      );
    });

    test('the revision notifier starts at zero and counts up', () {
      final notifier = container.read(listeningReviewRevisionProvider.notifier);

      expect(container.read(listeningReviewRevisionProvider), 0);
      notifier
        ..bump()
        ..bump();
      expect(container.read(listeningReviewRevisionProvider), 2);
    });
  });

  group('detail providers', () {
    test('entry, records and neighbours read the catalogue', () async {
      await _insertRun(database, runId: 'run-1', total: 1);
      await _insertRun(database, runId: 'run-2', total: 1);
      await _insertQso(database, runId: 'run-1');

      final entry = await container.read(
        practiceRunEntryProvider('run-1').future,
      );
      expect(entry?.summary.runId, 'run-1');
      expect(
        await container.read(practiceRunEntryProvider('nope').future),
        isNull,
      );

      final recordsSubscription = container.listen(
        practiceRunRecordsProvider('run-1'),
        (_, _) {},
      );
      addTearDown(recordsSubscription.close);
      final records = await container.read(
        practiceRunRecordsProvider('run-1').future,
      );
      expect(records, hasLength(1));

      final neighboursSubscription = container.listen(
        practiceRunNeighborsProvider(
          const PracticeRunNeighborsQuery(
            runId: 'run-1',
            filter: PracticeRunFilter.all,
          ),
        ),
        (_, _) {},
      );
      addTearDown(neighboursSubscription.close);
      final neighbours = await container.read(
        practiceRunNeighborsProvider(
          const PracticeRunNeighborsQuery(
            runId: 'run-1',
            filter: PracticeRunFilter.all,
          ),
        ).future,
      );
      expect(neighbours.earlier, isNull);
      expect(neighbours.newer, 'run-2');
    });

    test('the neighbour query is a value object', () {
      const query = PracticeRunNeighborsQuery(
        runId: 'run-1',
        filter: PracticeRunFilter.all,
      );

      expect(
        query,
        const PracticeRunNeighborsQuery(
          runId: 'run-1',
          filter: PracticeRunFilter.all,
        ),
      );
      expect(
        query.hashCode,
        const PracticeRunNeighborsQuery(
          runId: 'run-1',
          filter: PracticeRunFilter.all,
        ).hashCode,
      );
      expect(
        query,
        isNot(
          const PracticeRunNeighborsQuery(
            runId: 'run-2',
            filter: PracticeRunFilter.all,
          ),
        ),
      );
    });

    test('the recent reviewable run and history entries are exposed', () async {
      await _insertRun(database, runId: 'run-1', total: 1, reviewJson: '{}');

      expect(
        (await container.read(recentReviewableProvider.future))?.runId,
        'run-1',
      );
      expect(
        await container.read(practiceRunHistoryEntriesProvider.future),
        hasLength(1),
      );
    });
  });

  group('list meta providers', () {
    test('months and the recent summary come from the catalogue', () async {
      await _insertRun(database, runId: 'run-1', total: 1);

      expect(
        await container.read(practiceRunMonthsProvider.future),
        hasLength(1),
      );
      expect(
        (await container.read(recentReviewableSummaryProvider.future))?.runId,
        'run-1',
      );
    });
  });

  group('settings history provider', () {
    test('catalogue snapshots win and legacy prefs fill the gaps', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        reviewJson: _review('run-1').encode(),
      );
      final settings = await createTestSettings();
      await settings.saveSessionReview(_review('run-2'));
      final scoped = createTestContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          appSettingsProvider.overrideWithValue(settings),
        ],
      );
      addTearDown(scoped.dispose);

      final items = await scoped.read(
        practiceRunSettingsHistoryProvider.future,
      );

      expect(items.map((item) => item.review.metadata.runId).toSet(), {
        'run-1',
        'run-2',
      });
      expect(settingsHistoryItemCount(items), 2);
    });

    test('a snapshot that cannot be decoded is skipped', () async {
      await _insertRun(database, runId: 'run-1', reviewJson: 'not json');
      final settings = await createTestSettings();
      final scoped = createTestContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          appSettingsProvider.overrideWithValue(settings),
        ],
      );
      addTearDown(scoped.dispose);

      expect(
        await scoped.read(practiceRunSettingsHistoryProvider.future),
        isEmpty,
      );
    });
  });

  test('catalogue state preserves omitted fields in copyWith', () {
    const state = ListeningReviewCatalogState(
      items: [],
      counts: (total: 2, matching: 1),
      pageInfo: (hasMore: true, loadingMore: false, cursor: null),
    );

    final unchanged = state.copyWith(items: const []);
    expect(unchanged.counts, state.counts);
    expect(unchanged.pageInfo, state.pageInfo);

    final changed = state.copyWith(
      pageInfo: (hasMore: false, loadingMore: true, cursor: null),
    );
    expect(changed.hasMore, isFalse);
    expect(changed.loadingMore, isTrue);
  });

  group('catalogue notifier', () {
    test('builds the first page with both counts', () async {
      final store = _FakeListStore(
        (filter, page) async => PracticeRunPage(
          items: [_summary('run-1')],
          hasMore: true,
          cursor: const PracticeRunCursor(startedAtUtc: 1, runId: 'run-1'),
        ),
      );
      final scoped = createTestContainer(
        overrides: [practiceRunListStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);

      final state = await scoped.read(
        listeningReviewCatalogProvider(PracticeRunFilter.all).future,
      );

      expect(state.items, hasLength(1));
      expect(state.totalCount, 3);
      expect(state.matchingCount, 2);
      expect(state.hasMore, isTrue);
      expect(state.loadingMore, isFalse);
    });

    test('reload keeps the rows and a stale reload is discarded', () async {
      final store = _FakeListStore(
        (filter, page) async =>
            PracticeRunPage(items: [_summary('run-$page')], hasMore: false),
      );
      final scoped = createTestContainer(
        overrides: [practiceRunListStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final provider = listeningReviewCatalogProvider(PracticeRunFilter.all);
      final subscription = scoped.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await scoped.read(provider.future);
      final notifier = scoped.read(provider.notifier);

      unawaited(notifier.reload());
      unawaited(notifier.reload());
      await pumpEventQueue();

      expect(scoped.read(provider).requireValue.items.single.runId, 'run-2');
    });

    test('a failing reload surfaces the error', () async {
      var fail = false;
      final store = _FakeListStore((filter, page) async {
        if (fail) throw StateError('boom');
        return PracticeRunPage(items: [_summary('run-1')], hasMore: false);
      });
      final scoped = createTestContainer(
        overrides: [practiceRunListStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final provider = listeningReviewCatalogProvider(PracticeRunFilter.all);
      final subscription = scoped.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await scoped.read(provider.future);
      final notifier = scoped.read(provider.notifier);

      fail = true;
      await notifier.reload();

      expect(scoped.read(provider).hasError, isTrue);
    });

    test('loadMore appends, guards and recovers from an error', () async {
      var failNext = false;
      final store = _FakeListStore((filter, page) async {
        if (failNext) throw StateError('boom');
        return PracticeRunPage(
          items: [_summary('run-$page')],
          hasMore: page < 1,
          cursor: const PracticeRunCursor(startedAtUtc: 1, runId: 'run-x'),
        );
      });
      final scoped = createTestContainer(
        overrides: [practiceRunListStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final provider = listeningReviewCatalogProvider(PracticeRunFilter.all);
      final subscription = scoped.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await scoped.read(provider.future);
      final notifier = scoped.read(provider.notifier);

      // A second call while one is in flight is ignored.
      unawaited(notifier.loadMore());
      await notifier.loadMore();
      expect(scoped.read(provider).requireValue.items, hasLength(2));
      expect(scoped.read(provider).requireValue.hasMore, isFalse);

      // Nothing more to load.
      await notifier.loadMore();
      expect(scoped.read(provider).requireValue.items, hasLength(2));

      // A failing page leaves the rows untouched and clears the spinner.
      failNext = true;
      await notifier.loadMore();
      expect(scoped.read(provider).requireValue.items, hasLength(2));
    });

    test('loadMore clears the spinner when a follow-up page fails', () async {
      var failNext = false;
      final store = _FakeListStore((filter, page) async {
        if (failNext) throw StateError('boom');
        return PracticeRunPage(
          items: [_summary('run-1')],
          hasMore: true,
          cursor: const PracticeRunCursor(startedAtUtc: 1, runId: 'run-1'),
        );
      });
      final scoped = createTestContainer(
        overrides: [practiceRunListStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final provider = listeningReviewCatalogProvider(PracticeRunFilter.all);
      final subscription = scoped.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await scoped.read(provider.future);
      final notifier = scoped.read(provider.notifier);

      failNext = true;
      await notifier.loadMore();

      final state = scoped.read(provider).requireValue;
      expect(state.items, hasLength(1));
      expect(state.hasMore, isTrue);
      expect(state.loadingMore, isFalse);
    });

    test('loadMore does nothing without a value', () async {
      final store = _FakeListStore(
        (filter, page) async => throw StateError('boom'),
      );
      final scoped = createTestContainer(
        overrides: [practiceRunListStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final provider = listeningReviewCatalogProvider(PracticeRunFilter.all);
      final subscription = scoped.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      final notifier = scoped.read(provider.notifier);

      await pumpEventQueue();
      await notifier.loadMore();

      expect(scoped.read(provider).hasError, isTrue);
    });
  });

  group('mark controller', () {
    test('the key is a value object', () {
      const key = QsoMarkKey(runId: 'run-1', qsoId: 7);

      expect(key, const QsoMarkKey(runId: 'run-1', qsoId: 7));
      expect(key.hashCode, const QsoMarkKey(runId: 'run-1', qsoId: 7).hashCode);
      expect(key, isNot(const QsoMarkKey(runId: 'run-1', qsoId: 8)));
    });

    test('a confirmed row falls back to the persisted value', () {
      final controller = container.read(qsoMarkOverlayProvider.notifier);
      const key = QsoMarkKey(runId: 'run-1', qsoId: 1);

      expect(controller.isMarked(key, confirmed: true), isTrue);
      expect(controller.isMarked(key, confirmed: false), isFalse);
    });

    test('toggling writes the row and bumps the revision', () async {
      final store = _FakeMarkStore(() async => true);
      final scoped = createTestContainer(
        overrides: [practiceRunMarkStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final controller = scoped.read(qsoMarkOverlayProvider.notifier);
      const key = QsoMarkKey(runId: 'run-1', qsoId: 1);

      controller.toggle(key: key, confirmed: false);
      expect(scoped.read(qsoMarkOverlayProvider)[key], isTrue);

      await pumpEventQueue();
      expect(store.calls, 1);
      expect(scoped.read(listeningReviewRevisionProvider), 1);
      expect(controller.isMarked(key, confirmed: false), isTrue);
    });

    test('rapid toggles keep only the last selection', () async {
      final gate = Completer<bool>();
      final store = _FakeMarkStore(() => gate.future);
      final scoped = createTestContainer(
        overrides: [practiceRunMarkStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final controller = scoped.read(qsoMarkOverlayProvider.notifier);
      const key = QsoMarkKey(runId: 'run-1', qsoId: 1);

      controller
        ..toggle(key: key, confirmed: false)
        ..toggle(key: key, confirmed: false);
      gate.complete(true);
      await pumpEventQueue();

      expect(store.calls, 2);
      expect(controller.isMarked(key, confirmed: false), isFalse);
    });

    test('a refused write reverts and reports a failure', () async {
      final store = _FakeMarkStore(() async => false);
      final scoped = createTestContainer(
        overrides: [practiceRunMarkStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final controller = scoped.read(qsoMarkOverlayProvider.notifier);
      final failures = <QsoMarkFailure>[];
      final subscription = controller.failures.listen(failures.add);
      addTearDown(subscription.cancel);
      const key = QsoMarkKey(runId: 'run-1', qsoId: 1);

      controller.toggle(key: key, confirmed: false);
      await pumpEventQueue();

      expect(controller.isMarked(key, confirmed: false), isFalse);
      expect(failures, hasLength(1));
      expect(failures.single.key, key);
    });

    test('a throwing write reverts and logs', () async {
      final store = _FakeMarkStore(() async => throw StateError('boom'));
      final scoped = createTestContainer(
        overrides: [practiceRunMarkStoreProvider.overrideWithValue(store)],
      );
      addTearDown(scoped.dispose);
      final controller = scoped.read(qsoMarkOverlayProvider.notifier);
      const key = QsoMarkKey(runId: 'run-1', qsoId: 1);

      controller.toggle(key: key, confirmed: false);
      await pumpEventQueue();

      expect(controller.isMarked(key, confirmed: false), isFalse);
    });

    test(
      'reset clears the overlay and the failure stream stays usable',
      () async {
        final store = _FakeMarkStore(() async => true);
        final scoped = createTestContainer(
          overrides: [practiceRunMarkStoreProvider.overrideWithValue(store)],
        );
        addTearDown(scoped.dispose);
        final controller = scoped.read(qsoMarkOverlayProvider.notifier);
        const key = QsoMarkKey(runId: 'run-1', qsoId: 1);

        controller.toggle(key: key, confirmed: false);
        await pumpEventQueue();
        controller.reset();

        expect(scoped.read(qsoMarkOverlayProvider), isEmpty);
        expect(
          scoped.read(qsoMarkFailuresProvider),
          isA<AsyncValue<Object?>>(),
        );
      },
    );
  });
}
