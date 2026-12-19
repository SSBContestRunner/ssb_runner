import 'dart:async';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_detail_store.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/practice_run_detail_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/listening_review/blind_review_page.dart';
import 'package:ssb_runner/ui/listening_review/detail_qso_table.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_detail_page.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_routes.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../qso_voice_replay_fakes.dart';
import 'listening_review_ui_harness.dart';

/// A detail store that never answers, or always fails, without a database.
class _FakeDetailStore extends PracticeRunDetailStore {
  new({this.hang = false, this.fail = false}) : super(neverOpenedDatabase);

  final bool hang;
  final bool fail;

  int entries = 0;

  @override
  Future<PracticeRunEntry?> findEntry(String runId) {
    entries++;
    if (hang) return Completer<PracticeRunEntry?>().future;
    if (fail) {
      return Future<PracticeRunEntry?>.error(StateError('entry unavailable'));
    }
    return Future<PracticeRunEntry?>.value();
  }

  @override
  Future<({String? earlier, String? newer})> neighbors(
    String runId,
    PracticeRunFilter filter,
  ) async => (earlier: null, newer: null);

  @override
  Future<PracticeRunSummary?> recentReviewable() async => null;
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

  Future<ReviewHarness> pumpDetail(
    WidgetTester tester, {
    String runId = 'run-1',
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
          key: const Key('openDetail'),
          onPressed: () => openListeningReviewDetail(context, runId: runId),
          child: const Text('open'),
        ),
      ),
      overrides: [
        ...harness.overrides,
        ...extraOverrides,
        if (buildOverrides != null) ...buildOverrides(harness),
      ],
    );
    await tester.tap(find.byKey(const Key('openDetail')));
    await pumpFrames(tester);
    return harness;
  }

  final startedAt = DateTime.utc(2026, 11, 10, 9).millisecondsSinceEpoch;

  Future<int> seedRun(
    AppDatabase database, {
    String runId = 'run-1',
    String? reviewJson,
    String? contestName = 'CQ WPX',
    int total = 1,
    int effective = 1,
    int correct = 0,
    int errors = 1,
    int? startedAtUtc,
    bool withQso = true,
  }) async {
    await insertReviewRun(
      database,
      runId: runId,
      startedAtUtc: startedAtUtc ?? startedAt,
      contestId: 'CQ-WPX',
      contestName: contestName,
      modeId: 'run',
      difficultyId: 'standard',
      reviewJson: reviewJson,
      source: reviewJson == null ? 'qso' : 'review',
      effective: effective,
      correct: correct,
      total: total,
      errors: errors,
    );
    if (!withQso) return 0;
    const spoken = 'zero zero one';
    final qsoId = await insertReviewQso(
      database,
      runId: runId,
      callsign: 'A1AAB',
      accentDir: 'US',
      phonicType: 'standard',
      callPhonicDirs: 'ICAO,ICAO,ICAO,ICAO,ICAO',
      exchangePhonicDirs: List<String>.filled(
        spoken.length,
        'Number',
      ).join(','),
      exchangeReadText: spoken,
    );
    return qsoId;
  }

  String reviewJson({
    String runId = 'run-1',
    int qsoCount = 0,
    int correctCount = 0,
  }) => TrainingRunReview(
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
        startedAt: DateTime.utc(2026, 11, 10, 9),
      ),
    ),
    tally: TrainingRunTally(
      score: TrainingRunScore(
        score: 0,
        qsoCount: qsoCount,
        correctCount: correctCount,
      ),
      errors: const TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
    ),
    timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 11, 10, 10)),
  ).encode();

  testWidgets('shows a spinner while the entry query is pending', (
    tester,
  ) async {
    final harness = await pumpDetail(
      tester,
      extraOverrides: [
        practiceRunDetailStoreProvider.overrideWithValue(
          _FakeDetailStore(hang: true),
        ),
      ],
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('shows the failure message and retries the entry query', (
    tester,
  ) async {
    final store = _FakeDetailStore(fail: true);
    final harness = await pumpDetail(
      tester,
      extraOverrides: [practiceRunDetailStoreProvider.overrideWithValue(store)],
    );

    expect(find.text(l10n.detailLoadFailed), findsOneWidget);
    final before = store.entries;

    await tester.tap(find.text(l10n.retry));
    await pumpFrames(tester, frames: 4);

    expect(store.entries, greaterThan(before));
    expect(find.text(l10n.detailLoadFailed), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('shows the load-failure message for a run that left the '
      'catalogue', (tester) async {
    final harness = await pumpDetail(tester, runId: 'missing');

    expect(find.text(l10n.detailLoadFailed), findsOneWidget);
    expect(find.text(l10n.historyNoMatchBody), findsOneWidget);
    expect(find.text(l10n.retry), findsNothing);

    await harness.dispose();
  });

  testWidgets('shows a spinner while the record stream is pending', (
    tester,
  ) async {
    final rows = StreamController<List<QsoTableData>>();
    addTearDown(rows.close);
    final harness = await pumpDetail(
      tester,
      seed: seedRun,
      extraOverrides: [
        practiceRunRecordsProvider('run-1').overrideWith((ref) => rows.stream),
      ],
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(DetailQsoTable), findsNothing);

    await harness.dispose();
  });

  testWidgets('shows the failure message and retries the record stream', (
    tester,
  ) async {
    final harness = await pumpDetail(
      tester,
      seed: seedRun,
      extraOverrides: [
        practiceRunRecordsProvider('run-1').overrideWith(
          (ref) =>
              Stream<List<QsoTableData>>.error(StateError('rows unavailable')),
        ),
      ],
    );

    expect(find.text(l10n.detailLoadFailed), findsOneWidget);

    await tester.tap(find.text(l10n.retry));
    await pumpFrames(tester, frames: 4);

    expect(find.text(l10n.detailLoadFailed), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('shows the no-details message for a run without records', (
    tester,
  ) async {
    final harness = await pumpDetail(
      tester,
      seed: (database) =>
          seedRun(database, total: 0, effective: 0, errors: 0, withQso: false),
    );

    expect(find.text(l10n.detailNoDetailsTitle), findsOneWidget);
    expect(find.text(l10n.detailNoDetailsBody), findsOneWidget);
    expect(find.byKey(const Key('blindReviewButton')), findsNothing);

    await harness.dispose();
  });

  testWidgets(
    'shows the no-match message when the row filter matches nothing',
    (tester) async {
      final harness = await pumpDetail(tester, seed: seedRun);

      expect(find.byType(DetailQsoTable), findsOneWidget);

      await tester.tap(find.text(l10n.detailFilterMarked));
      await pumpFrames(tester, frames: 4);

      expect(find.text(l10n.historyNoMatchTitle), findsOneWidget);
      expect(find.text(l10n.historyNoMatchBody), findsOneWidget);
      expect(find.byType(DetailQsoTable), findsNothing);

      await harness.dispose();
    },
  );

  testWidgets('counts a stored review snapshot with duplicates', (
    tester,
  ) async {
    final harness = await pumpDetail(
      tester,
      seed: (database) => seedRun(database, reviewJson: reviewJson()),
    );

    expect(find.text(l10n.detailQsoWithDuplicates(0, 1)), findsOneWidget);
    expect(find.text(l10n.detailLegacySummary), findsNothing);
    expect(find.byType(DetailQsoTable), findsOneWidget);

    await harness.dispose();
  });

  testWidgets('ignores an unreadable review snapshot', (tester) async {
    final harness = await pumpDetail(
      tester,
      seed: (database) => seedRun(database, reviewJson: 'not json'),
    );

    expect(find.text(l10n.detailQsoCount(1)), findsOneWidget);
    expect(find.byType(DetailQsoTable), findsOneWidget);

    await harness.dispose();
  });

  testWidgets('counts a marked record in the filter tabs', (tester) async {
    final harness = await pumpDetail(
      tester,
      seed: (database) async {
        await seedRun(database);
        await insertReviewQso(
          database,
          runId: 'run-1',
          callsign: 'A2AAA',
          callsignCorrect: 'A2AAA',
          exchange: '002',
          exchangeCorrect: '002',
          isMarked: true,
        );
      },
    );

    expect(find.byKey(const Key('detailRow_1')), findsOneWidget);
    expect(find.byKey(const Key('detailRow_2')), findsOneWidget);

    await tester.tap(find.text(l10n.detailFilterMarked));
    await pumpFrames(tester, frames: 4);

    expect(find.byKey(const Key('detailRow_1')), findsNothing);
    expect(find.byKey(const Key('detailRow_2')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('switches to the neighbouring runs', (tester) async {
    final harness = await pumpDetail(
      tester,
      runId: 'run-2',
      seed: (database) async {
        await seedRun(
          database,
          startedAtUtc: startedAt - 60000,
          contestName: 'Earlier run',
        );
        await seedRun(database, runId: 'run-2');
        await seedRun(
          database,
          runId: 'run-3',
          startedAtUtc: startedAt + 60000,
          contestName: 'Newer run',
        );
      },
    );

    expect(find.textContaining('CQ WPX'), findsWidgets);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('nextRunButton')),
        matching: find.byType(OutlinedButton),
      ),
    );
    await pumpFrames(tester);

    expect(find.textContaining('Newer run'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('previousRunButton')),
        matching: find.byType(OutlinedButton),
      ),
    );
    await pumpFrames(tester);

    expect(find.textContaining('CQ WPX'), findsWidgets);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('opens the blind review page', (tester) async {
    final harness = await pumpDetail(tester, seed: seedRun);

    await tester.tap(find.byKey(const Key('blindReviewButton')));
    await pumpFrames(tester);

    expect(find.byType(BlindReviewPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    // The focused input keeps a cursor timer alive, so the route has to leave
    // before the in-memory database can close.
    await tester.tap(find.byKey(const Key('blindExitButton')));
    await pumpFrames(tester, frames: 8);

    await harness.dispose();
  });

  testWidgets('changes the replay content', (tester) async {
    final harness = await pumpDetail(tester, seed: seedRun);

    final dropdown = tester.widget<DropdownButton<ReplayContent>>(
      find.byKey(const Key('replayContentDropdown')),
    );
    dropdown.onChanged!(ReplayContent.callOnly);
    await pumpFrames(tester, frames: 4);

    expect(
      tester
          .widget<DropdownButton<ReplayContent>>(
            find.byKey(const Key('replayContentDropdown')),
          )
          .value,
      ReplayContent.callOnly,
    );
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('toasts a replay failure', (tester) async {
    final harness = await pumpDetail(tester, seed: seedRun);
    harness.replay.pcm = const <int>[];

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('detailRow_1')),
        matching: find.byType(InkResponse),
      ),
    );
    await pumpFrames(tester);
    await pumpToastFrames(tester);

    expect(find.text(l10n.replayFailedEmpty), findsOneWidget);

    await settleToasts(tester);
    await harness.dispose();
  });

  testWidgets('stops the replay when the page is disposed', (tester) async {
    final harness = await pumpDetail(tester, seed: seedRun);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('detailRow_1')),
        matching: find.byType(InkResponse),
      ),
    );
    await pumpFrames(tester);

    final finishes = harness.replay.finishCalls;

    await tester.tap(find.byKey(const Key('detailBackButton')));
    await pumpFrames(tester);

    expect(find.byType(ListeningReviewDetailPage), findsNothing);
    expect(harness.replay.finishCalls, greaterThan(finishes));
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });
}
