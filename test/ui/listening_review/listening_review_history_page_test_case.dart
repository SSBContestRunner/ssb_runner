import 'dart:async';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_list_store.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/ui/listening_review/history_table.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_detail_page.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_history_page.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_routes.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../qso_voice_replay_fakes.dart';
import 'listening_review_ui_harness.dart';

/// A catalogue store that never answers, or always fails, without touching a
/// database.
class _FakeListStore extends PracticeRunListStore {
  new({this.hang = false, this.fail = false}) : super(neverOpenedDatabase);

  final bool hang;
  final bool fail;

  int queries = 0;

  Future<T> _guard<T>(T value) {
    if (hang) return Completer<T>().future;
    if (fail) return Future<T>.error(StateError('catalogue unavailable'));
    return Future<T>.syncValue(value);
  }

  @override
  Future<PracticeRunPage> queryPage(
    PracticeRunFilter filter, {
    PracticeRunCursor? cursor,
    int limit = 50,
  }) {
    queries++;
    return _guard(const PracticeRunPage(items: [], hasMore: false));
  }

  @override
  Future<int> countAll() => _guard(0);

  @override
  Future<int> countMatching(PracticeRunFilter filter) => _guard(0);

  @override
  Future<List<PracticeRunMonth>> availableMonths() => _guard(const []);
}

/// Serves the first catalogue page from the real database and never answers
/// the keyset follow-up, so `loadingMore` stays observable.
class _PagingListStore extends PracticeRunListStore {
  new(super.database);

  int queries = 0;

  @override
  Future<PracticeRunPage> queryPage(
    PracticeRunFilter filter, {
    PracticeRunCursor? cursor,
    int limit = 50,
  }) {
    queries++;
    if (cursor != null) return Completer<PracticeRunPage>().future;
    return super.queryPage(filter, limit: limit);
  }
}

class _RunningMigration extends ListeningReviewMigrationNotifier {
  @override
  ListeningReviewMigrationState build() => const ListeningReviewMigrationState(
    phase: ListeningReviewMigrationPhase.running,
    processed: 3,
    total: 10,
  );
}

class _UnknownTotalMigration extends ListeningReviewMigrationNotifier {
  @override
  ListeningReviewMigrationState build() => const ListeningReviewMigrationState(
    phase: ListeningReviewMigrationPhase.running,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> pumpFrames(WidgetTester tester, {int frames = 12}) async {
    for (var frame = 0; frame < frames; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<ReviewHarness> pumpHistory(
    WidgetTester tester, {
    Future<void> Function(AppDatabase database)? seed,
    List<Override> extraOverrides = const [],
    List<Override> Function(ReviewHarness harness)? buildOverrides,
    Size size = const Size(1400, 1000),
  }) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    if (seed != null) await seed(harness.database);

    await pumpScopedApp(
      tester,
      Builder(
        builder: (context) => TextButton(
          key: const Key('openHistory'),
          onPressed: () => openListeningReviewHistory(context),
          child: const Text('open'),
        ),
      ),
      overrides: [
        ...harness.overrides,
        ...extraOverrides,
        if (buildOverrides != null) ...buildOverrides(harness),
      ],
    );
    await tester.tap(find.byKey(const Key('openHistory')));
    await pumpFrames(tester);
    return harness;
  }

  Future<void> seedOneRun(AppDatabase database) async {
    await insertReviewRun(
      database,
      runId: 'run-1',
      startedAtUtc: DateTime.utc(2026, 11, 10, 9).millisecondsSinceEpoch,
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'run',
      difficultyId: 'standard',
      effective: 1,
      total: 1,
      errors: 1,
    );
    await insertReviewQso(
      database,
      runId: 'run-1',
      callsign: 'A1AAB',
      accentDir: 'US',
      phonicType: 'standard',
      callPhonicDirs: 'ICAO,ICAO,ICAO,ICAO,ICAO',
      exchangePhonicDirs: 'Number,Number,Number',
      exchangeReadText: 'zero zero one',
    );
  }

  Future<void> seedManyRuns(AppDatabase database) async {
    final base = DateTime.utc(2026, 11, 10).millisecondsSinceEpoch;
    for (var index = 0; index < 60; index++) {
      await insertReviewRun(
        database,
        runId: 'run-${index.toString().padLeft(2, '0')}',
        startedAtUtc: base + index * 60000,
        contestId: 'CQ-WPX',
        modeId: 'run',
        difficultyId: 'standard',
        effective: 1,
        correct: 1,
        total: 1,
      );
    }
  }

  testWidgets('shows a spinner while the catalogue query is pending', (
    tester,
  ) async {
    final harness = await pumpHistory(
      tester,
      extraOverrides: [
        practiceRunListStoreProvider.overrideWithValue(
          _FakeListStore(hang: true),
        ),
      ],
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('shows the failure message and retries the catalogue', (
    tester,
  ) async {
    final store = _FakeListStore(fail: true);
    final harness = await pumpHistory(
      tester,
      extraOverrides: [practiceRunListStoreProvider.overrideWithValue(store)],
    );

    expect(find.text(l10n.historyLoadFailed), findsOneWidget);
    final before = store.queries;

    await tester.tap(find.text(l10n.retry));
    await pumpFrames(tester, frames: 4);

    expect(store.queries, greaterThan(before));
    expect(find.text(l10n.historyLoadFailed), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('shows the empty catalogue message without any run', (
    tester,
  ) async {
    final harness = await pumpHistory(tester);

    expect(find.text(l10n.historyEmptyTitle), findsOneWidget);
    expect(find.text(l10n.historyEmptyBody), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('reviewRecentRunButton')),
    );
    expect(button.onPressed, isNull);

    await harness.dispose();
  });

  testWidgets('shows the no-match message when the filter matches nothing', (
    tester,
  ) async {
    final harness = await pumpHistory(tester, seed: seedOneRun);

    expect(find.byType(HistoryTableRow), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await pumpFrames(tester);

    expect(find.text(l10n.historyNoMatchTitle), findsOneWidget);
    expect(find.text(l10n.historyNoMatchBody), findsOneWidget);
    expect(find.byType(HistoryTableRow), findsNothing);

    await harness.dispose();
  });

  testWidgets('opens a run from the desktop table and reloads on return', (
    tester,
  ) async {
    final harness = await pumpHistory(tester, seed: seedOneRun);

    expect(find.byType(HistoryTableHeader), findsOneWidget);
    expect(find.byType(HistoryTableRow), findsOneWidget);
    expect(find.text(l10n.practiceRunCountAll(1)), findsOneWidget);

    await tester.tap(find.byKey(const Key('historyRow_run-1')));
    await pumpFrames(tester);

    expect(find.byType(ListeningReviewDetailPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('detailBackButton')));
    await pumpFrames(tester);

    expect(find.byType(ListeningReviewHistoryPage), findsOneWidget);
    expect(find.byType(HistoryTableRow), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('renders mobile cards on a narrow surface', (tester) async {
    final harness = await pumpHistory(
      tester,
      seed: seedOneRun,
      size: const Size(600, 1000),
    );

    expect(find.byType(HistoryMobileCard), findsOneWidget);
    expect(find.byType(HistoryTableHeader), findsNothing);

    await tester.tap(find.byKey(const Key('historyRow_run-1')));
    await pumpFrames(tester);

    expect(find.byType(ListeningReviewDetailPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('the back button leaves the history page', (tester) async {
    final harness = await pumpHistory(tester, seed: seedOneRun);

    await tester.tap(find.widgetWithText(OutlinedButton, l10n.backToMain));
    await pumpFrames(tester);

    expect(find.byType(ListeningReviewHistoryPage), findsNothing);
    expect(find.byKey(const Key('openHistory')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('shows the migration progress while the migration runs', (
    tester,
  ) async {
    final harness = await pumpHistory(
      tester,
      extraOverrides: [
        listeningReviewMigrationProvider.overrideWith(_RunningMigration.new),
      ],
    );

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text(l10n.historyMigrationProgress(3, 10)), findsOneWidget);

    await harness.dispose();
  });

  testWidgets('shows an indeterminate progress bar for an unknown total', (
    tester,
  ) async {
    final harness = await pumpHistory(
      tester,
      extraOverrides: [
        listeningReviewMigrationProvider.overrideWith(
          _UnknownTotalMigration.new,
        ),
      ],
    );

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text(l10n.historyMigrationProgress(0, 0)), findsOneWidget);

    await harness.dispose();
  });

  testWidgets('the recent-run button opens the newest reviewable run', (
    tester,
  ) async {
    final harness = await pumpHistory(tester, seed: seedOneRun);

    final button = tester.widget<FilledButton>(
      find.byKey(const Key('reviewRecentRunButton')),
    );
    expect(button.onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('reviewRecentRunButton')));
    await pumpFrames(tester);

    expect(find.byType(ListeningReviewDetailPage), findsOneWidget);

    await harness.dispose();
  });

  testWidgets('loads the next page when the list reaches its end', (
    tester,
  ) async {
    final harness = await pumpHistory(
      tester,
      seed: seedManyRuns,
      buildOverrides: (harness) => [
        practiceRunListStoreProvider.overrideWithValue(
          _PagingListStore(harness.database),
        ),
      ],
    );

    expect(find.text(l10n.practiceRunCountAll(60)), findsOneWidget);
    expect(find.text(l10n.historyLoadingMore), findsNothing);

    final list = tester.widget<ListView>(find.byType(ListView));
    final controller = list.controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();

    expect(find.text(l10n.historyLoadingMore), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('ignores a repeated filter and resets the scroll for a new one', (
    tester,
  ) async {
    final harness = await pumpHistory(tester, seed: seedManyRuns);

    final menus = tester
        .widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
        .toList();
    expect(menus, hasLength(4));

    // The same value is a no-op.
    menus[1].onChanged!('');
    await tester.pump();
    expect(find.text(l10n.practiceRunCountAll(60)), findsOneWidget);

    // A new value narrows the catalogue and rewinds the list.
    final list = tester.widget<ListView>(find.byType(ListView));
    list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
    await tester.pump();

    menus[2].onChanged!('pileup');
    await pumpFrames(tester);

    expect(find.text(l10n.historyNoMatchTitle), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });
}
