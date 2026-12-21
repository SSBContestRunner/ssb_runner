import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/listening_review_queries.dart';
import 'package:ssb_runner/db/practice_run_detail_store.dart';
import 'package:ssb_runner/db/practice_run_list_store.dart';
import 'package:ssb_runner/db/practice_run_mark_store.dart';
import 'package:ssb_runner/db/practice_run_settlement_store.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/ranked_run_summary.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

final int _november = DateTime.utc(2026, 11, 10).millisecondsSinceEpoch;
final int _december = DateTime.utc(2026, 12, 10).millisecondsSinceEpoch;

Future<void> _insertRun(
  AppDatabase database, {
  required String runId,
  int? startedAtUtc,
  bool estimated = false,
  int? endedAtUtc,
  String? contestId,
  String? contestName,
  String? modeId,
  String? difficultyId,
  String? reviewJson,
  String source = 'qso',
  int effective = 0,
  int correct = 0,
  int total = 0,
  int errors = 0,
  int marked = 0,
}) async {
  await database
      .into(database.practiceRunTable)
      .insertOnConflictUpdate(
        PracticeRunTableCompanion.insert(
          runId: runId,
          startedAtUtc: Value(startedAtUtc),
          startedAtEstimated: Value(estimated),
          endedAtUtc: Value(endedAtUtc),
          contestId: Value(contestId),
          contestName: Value(contestName),
          modeId: Value(modeId),
          difficultyId: Value(difficultyId),
          reviewJson: Value(reviewJson),
          summarySource: source,
          effectiveQsoCount: Value(effective),
          correctQsoCount: Value(correct),
          totalRecordCount: Value(total),
          errorRecordCount: Value(errors),
          markedRecordCount: Value(marked),
        ),
      );
}

Future<int> _insertQso(
  AppDatabase database, {
  required String runId,
  String callsign = 'A1AAA',
  String callsignCorrect = 'A1AAA',
  String exchange = '001',
  String exchangeCorrect = '001',
  bool isMarked = false,
}) {
  return database
      .into(database.qsoTable)
      .insert(
        QsoTableCompanion.insert(
          utcInSeconds: 0,
          runId: runId,
          stationCallsign: 'MYCALL',
          callsign: callsign,
          callsignCorrect: callsignCorrect,
          exchange: exchange,
          exchangeCorrect: exchangeCorrect,
          isMarked: Value(isMarked),
        ),
      );
}

String _reviewJson(String runId) => _review(runId).encode();

TrainingRunReview _review(
  String runId, {
  int qsoCount = 2,
  int correctCount = 1,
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
      startedAt: DateTime.utc(2026, 11, 10, 10),
    ),
  ),
  tally: TrainingRunTally(
    score: TrainingRunScore(
      score: qsoCount * 3,
      qsoCount: qsoCount,
      correctCount: correctCount,
    ),
    errors: const TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 11, 10, 11)),
);

RankedRunSummary _rankedSummary({int verifiedQsoCount = 4}) => RankedRunSummary(
  verdict: const RankedVerdict(initialStatus: 'verified', status: 'verified'),
  score: RankedScore(
    verifiedScore: verifiedQsoCount * 3,
    verifiedQsoCount: verifiedQsoCount,
    normalizedScore: verifiedQsoCount * 10.0,
  ),
  pack: const RankedPackIdentity(packHash: 'abc123', packLength: 10),
  versions: const RankedVersions(
    contentVersion: 'c1',
    generatorVersion: 1,
    rulesetVersion: 1,
    seedPoolVersion: 1,
  ),
);

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() => database.close());

  group('listeningReviewQueries', () {
    test('the filter expression narrows by every dimension', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        startedAtUtc: _november,
        contestId: 'CQ-WPX',
        modeId: 'run',
        difficultyId: 'standard',
        marked: 1,
        total: 1,
      );
      await _insertRun(
        database,
        runId: 'run-2',
        startedAtUtc: _december,
        contestId: 'ARRL-DX',
        modeId: 'pileup',
        difficultyId: 'hard',
        total: 1,
      );
      await _insertRun(database, runId: 'run-3');
      final store = PracticeRunListStore(database);

      expect(await store.countAll(), 3);
      expect(await store.countMatching(PracticeRunFilter.all), 3);
      expect(
        await store.countMatching(
          const PracticeRunFilter(month: PracticeRunMonth(2026, 11)),
        ),
        1,
      );
      expect(
        await store.countMatching(
          const PracticeRunFilter(
            criteria: PracticeRunCriteria(contestId: 'ARRL-DX'),
          ),
        ),
        1,
      );
      expect(
        await store.countMatching(
          const PracticeRunFilter(criteria: PracticeRunCriteria(modeId: 'run')),
        ),
        1,
      );
      expect(
        await store.countMatching(
          const PracticeRunFilter(
            criteria: PracticeRunCriteria(difficultyId: 'hard'),
          ),
        ),
        1,
      );
      expect(
        await store.countMatching(const PracticeRunFilter(markedOnly: true)),
        1,
      );
    });

    test('a row maps back to a summary and a companion', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        startedAtUtc: _november,
        estimated: true,
        endedAtUtc: _december,
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX',
        modeId: 'run',
        difficultyId: 'standard',
        reviewJson: '{}',
        source: 'review',
        effective: 2,
        correct: 1,
        total: 3,
        errors: 1,
        marked: 2,
      );

      final row = await database.select(database.practiceRunTable).getSingle();
      final summary = listeningReviewSummaryFromRow(row);

      expect(summary.runId, 'run-1');
      expect(
        summary.schedule.startedAtUtc,
        DateTime.fromMillisecondsSinceEpoch(_november, isUtc: true),
      );
      expect(summary.schedule.startedAtEstimated, isTrue);
      expect(
        summary.schedule.endedAtUtc,
        DateTime.fromMillisecondsSinceEpoch(_december, isUtc: true),
      );
      expect(summary.setup.source, PracticeRunSource.review);
      expect(summary.counts.effectiveQsoCount, 2);
      expect(summary.counts.correctQsoCount, 1);
      expect(summary.counts.totalRecordCount, 3);
      expect(summary.counts.errorRecordCount, 1);
      expect(summary.counts.markedRecordCount, 2);

      final companion = listeningReviewCompanionFromData(row);
      expect(companion.runId.value, 'run-1');
      expect(companion.startedAtUtc.value, _november);
      expect(companion.summarySource.value, 'review');
      expect(companion.markedRecordCount.value, 2);
    });

    test('a row without timestamps maps to an unknown schedule', () async {
      await _insertRun(database, runId: 'run-1');

      final row = await database.select(database.practiceRunTable).getSingle();
      final summary = listeningReviewSummaryFromRow(row);

      expect(summary.schedule.startedAtUtc, isNull);
      expect(summary.schedule.endedAtUtc, isNull);
      expect(summary.setup.source, PracticeRunSource.qso);
    });

    test('an entry maps to a companion', () async {
      const entry = PracticeRunEntry(
        summary: PracticeRunSummary(
          runId: 'run-1',
          schedule: PracticeRunSchedule(),
          setup: PracticeRunSetup(
            contest: PracticeRunContest(contestId: 'CQ-WPX'),
            source: PracticeRunSource.header,
          ),
          counts: PracticeRunCounts(),
        ),
        reviewJson: '{}',
      );
      const counts = PracticeRunCounts(
        score: QsoScoreCounts(effective: 4, correct: 3),
        records: QsoRecordCounts(total: 5, errors: 1, marked: 2),
      );

      final companion = listeningReviewCompanionFrom(entry, counts);

      expect(companion.runId.value, 'run-1');
      expect(companion.startedAtUtc.value, isNull);
      expect(companion.reviewJson.value, '{}');
      expect(companion.summarySource.value, 'header');
      expect(companion.effectiveQsoCount.value, 4);
      expect(companion.correctQsoCount.value, 3);
      expect(companion.totalRecordCount.value, 5);
      expect(companion.errorRecordCount.value, 1);
      expect(companion.markedRecordCount.value, 2);
    });
  });

  group('PracticeRunListStore', () {
    test('pages newest first with a stable cursor', () async {
      await _insertRun(database, runId: 'run-a', startedAtUtc: _november);
      await _insertRun(database, runId: 'run-b', startedAtUtc: _november);
      await _insertRun(database, runId: 'run-c', startedAtUtc: _december);
      await _insertRun(database, runId: 'run-d');
      final store = PracticeRunListStore(database);

      final first = await store.queryPage(PracticeRunFilter.all, limit: 2);

      expect(first.items.map((item) => item.runId), ['run-c', 'run-b']);
      expect(first.hasMore, isTrue);
      expect(first.cursor?.runId, 'run-b');
      expect(first.cursor?.startedAtUtc, _november);

      final second = await store.queryPage(
        PracticeRunFilter.all,
        cursor: first.cursor,
        limit: 2,
      );

      expect(second.items.map((item) => item.runId), ['run-a', 'run-d']);
      expect(second.hasMore, isFalse);
    });

    test('an empty catalogue pages without a cursor', () async {
      final page = await PracticeRunListStore(database)
          .queryPage(PracticeRunFilter.all);

      expect(page.items, isEmpty);
      expect(page.hasMore, isFalse);
      expect(page.cursor, isNull);
    });

    test('a cursor without a start only continues the unknown rows', () async {
      await _insertRun(database, runId: 'run-a');
      await _insertRun(database, runId: 'run-b');
      final store = PracticeRunListStore(database);

      final page = await store.queryPage(
        PracticeRunFilter.all,
        cursor: const PracticeRunCursor(startedAtUtc: null, runId: 'run-b'),
      );

      expect(page.items.map((item) => item.runId), ['run-a']);
    });

    test('availableMonths lists distinct local months newest first', () async {
      await _insertRun(database, runId: 'run-1', startedAtUtc: _november);
      await _insertRun(database, runId: 'run-2', startedAtUtc: _november);
      await _insertRun(database, runId: 'run-3', startedAtUtc: _december);
      await _insertRun(database, runId: 'run-4');

      final months = await PracticeRunListStore(database).availableMonths();

      final november = DateTime.fromMillisecondsSinceEpoch(
        _november,
        isUtc: true,
      ).toLocal();
      final december = DateTime.fromMillisecondsSinceEpoch(
        _december,
        isUtc: true,
      ).toLocal();

      expect(months, [
        PracticeRunMonth(december.year, december.month),
        PracticeRunMonth(november.year, november.month),
      ]);
    });

    test(
      'availableMonths orders months that fall in different years',
      () async {
        final older = DateTime.utc(2025, 12, 10, 12).millisecondsSinceEpoch;
        final newer = DateTime.utc(2026, 1, 10, 12).millisecondsSinceEpoch;
        await _insertRun(database, runId: 'run-old', startedAtUtc: older);
        await _insertRun(database, runId: 'run-new', startedAtUtc: newer);

        final months = await PracticeRunListStore(database).availableMonths();

        expect(months.first.year, 2026);
        expect(months.first.month, 1);
        expect(months.last.year, 2025);
        expect(months.last.month, 12);
      },
    );
  });

  group('PracticeRunDetailStore', () {
    test('findEntry returns null for an unknown run', () async {
      expect(await PracticeRunDetailStore(database).findEntry('nope'), isNull);
    });

    test('findEntry returns the row with its snapshot', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        reviewJson: _reviewJson('run-1'),
        source: 'review',
      );

      final entry = await PracticeRunDetailStore(database).findEntry('run-1');

      expect(entry?.summary.runId, 'run-1');
      expect(entry?.hasReviewSnapshot, isTrue);
    });

    test('recentReviewable needs rows and picks the newest', () async {
      final store = PracticeRunDetailStore(database);

      expect(await store.recentReviewable(), isNull);
      expect(await store.hasReviewableRuns(), isFalse);

      await _insertRun(
        database,
        runId: 'run-old',
        startedAtUtc: _november,
        total: 2,
      );
      await _insertRun(
        database,
        runId: 'run-new',
        startedAtUtc: _december,
        total: 1,
      );
      await _insertRun(database, runId: 'run-empty', startedAtUtc: _december);

      expect((await store.recentReviewable())?.runId, 'run-new');
      expect(await store.hasReviewableRuns(), isTrue);
    });

    test('review entries and completed counts need a snapshot', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        startedAtUtc: _november,
        reviewJson: _reviewJson('run-1'),
      );
      await _insertRun(database, runId: 'run-2', startedAtUtc: _december);
      final store = PracticeRunDetailStore(database);

      expect((await store.recentEntries()).map((e) => e.summary.runId), [
        'run-1',
      ]);
      expect((await store.recentReviewEntries()).map((e) => e.summary.runId), [
        'run-1',
      ]);
      expect(await store.countCompleted(), 1);
    });

    test('neighbors of an unknown run are both null', () async {
      expect(
        await PracticeRunDetailStore(database)
            .neighbors('nope', PracticeRunFilter.all),
        (earlier: null, newer: null),
      );
    });

    test('neighbors follow the filtered ordering', () async {
      await _insertRun(database, runId: 'run-1', startedAtUtc: _november);
      await _insertRun(database, runId: 'run-2', startedAtUtc: _november);
      await _insertRun(database, runId: 'run-3', startedAtUtc: _december);
      await _insertRun(database, runId: 'run-4');
      final store = PracticeRunDetailStore(database);

      expect(await store.neighbors('run-2', PracticeRunFilter.all), (
        earlier: 'run-1',
        newer: 'run-3',
      ));
      expect(await store.neighbors('run-3', PracticeRunFilter.all), (
        earlier: 'run-2',
        newer: null,
      ));
      expect(await store.neighbors('run-1', PracticeRunFilter.all), (
        earlier: 'run-4',
        newer: 'run-2',
      ));
      expect(await store.neighbors('run-4', PracticeRunFilter.all), (
        earlier: null,
        newer: 'run-1',
      ));
    });

    test('neighbors respect the filter', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        startedAtUtc: _november,
        contestId: 'CQ-WPX',
      );
      await _insertRun(
        database,
        runId: 'run-2',
        startedAtUtc: _december,
        contestId: 'ARRL-DX',
      );
      final store = PracticeRunDetailStore(database);

      expect(
        await store.neighbors(
          'run-1',
          const PracticeRunFilter(
            criteria: PracticeRunCriteria(contestId: 'CQ-WPX'),
          ),
        ),
        (earlier: null, newer: null),
      );
    });

    test('decodePracticeReview mirrors the shared decoder', () {
      expect(decodePracticeReview(null), isNull);
      expect(decodePracticeReview(''), isNull);
      expect(decodePracticeReview('not json'), isNull);
      expect(decodePracticeReview(_reviewJson('run-1')), isNotNull);
    });
  });

  group('PracticeRunWriteStore', () {
    test('refreshCounts is a no-op for an unknown run', () async {
      await PracticeRunWriteStore(database).refreshCounts('nope');

      expect(await database.select(database.practiceRunTable).get(), isEmpty);
    });

    test('refreshCounts rebuilds from rows without a snapshot', () async {
      await _insertRun(database, runId: 'run-1');
      await _insertQso(database, runId: 'run-1');
      await _insertQso(
        database,
        runId: 'run-1',
        callsign: 'A1AAB',
        callsignCorrect: 'A1AAC',
        isMarked: true,
      );

      await PracticeRunWriteStore(database).refreshCounts('run-1');

      final row = await database.select(database.practiceRunTable).getSingle();
      expect(row.totalRecordCount, 2);
      expect(row.errorRecordCount, 1);
      expect(row.markedRecordCount, 1);
      expect(row.effectiveQsoCount, 2);
      expect(row.correctQsoCount, 1);
    });

    test('refreshCounts keeps the snapshot score line', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        reviewJson: _reviewJson('run-1'),
        source: 'review',
      );
      await _insertQso(database, runId: 'run-1');

      await PracticeRunWriteStore(database).refreshCounts('run-1');

      final row = await database.select(database.practiceRunTable).getSingle();
      expect(row.effectiveQsoCount, 2);
      expect(row.correctQsoCount, 1);
      expect(row.totalRecordCount, 1);
    });

    test('refreshCounts keeps summary-only counts without QSO rows', () async {
      await _insertRun(
        database,
        runId: 'run-1',
        reviewJson: _review('run-1', qsoCount: 5, correctCount: 3).encode(),
        source: 'review',
      );

      await PracticeRunWriteStore(database).refreshCounts('run-1');

      final row = await database.select(database.practiceRunTable).getSingle();
      expect(row.effectiveQsoCount, 5);
      expect(row.correctQsoCount, 3);
      expect(row.totalRecordCount, 0);
      expect(row.errorRecordCount, 2);
      expect(row.markedRecordCount, 0);
    });

    test('refreshAllCounts and deleteAllCatalog cover every row', () async {
      await _insertRun(database, runId: 'run-1');
      await _insertRun(database, runId: 'run-2');
      await _insertQso(database, runId: 'run-1');
      final store = PracticeRunWriteStore(database);

      await store.refreshAllCounts();

      final rows = await database.select(database.practiceRunTable).get();
      expect(rows.map((row) => row.totalRecordCount), [1, 0]);

      await store.deleteAllCatalog();
      expect(await database.select(database.practiceRunTable).get(), isEmpty);
    });

    test('decodeStoredReview rejects unusable snapshots', () {
      expect(decodeStoredReview(null), isNull);
      expect(decodeStoredReview(''), isNull);
      expect(decodeStoredReview('{'), isNull);
      expect(decodeStoredReview(_reviewJson('run-1')), isNotNull);
    });
  });

  group('PracticeRunSettlementStore', () {
    test(
      'saveSummaryOnlyRun writes a ranked summary-only catalogue row',
      () async {
        final store = PracticeRunSettlementStore(database);
        final review = _review(
          'ranked-1',
          qsoCount: 4,
          correctCount: 4,
        ).withRanked(_rankedSummary());

        await store.saveSummaryOnlyRun(review);

        final page = await PracticeRunListStore(database)
            .queryPage(PracticeRunFilter.all);
        expect(page.items.map((item) => item.runId), ['ranked-1']);

        final detailStore = PracticeRunDetailStore(database);
        final entry = await detailStore.findEntry('ranked-1');
        expect(entry, isNotNull);
        final summary = entry!.summary;
        expect(summary.schedule.startedAtUtc, DateTime.utc(2026, 11, 10, 10));
        expect(summary.schedule.endedAtUtc, DateTime.utc(2026, 11, 10, 11));
        expect(summary.setup.contest.contestId, 'CQ-WPX');
        expect(summary.setup.contest.contestName, 'CQ WPX');
        expect(summary.setup.modeId, 'run');
        expect(summary.setup.difficultyId, 'standard');
        expect(summary.setup.source, PracticeRunSource.review);
        expect(summary.counts.effectiveQsoCount, 4);
        expect(summary.counts.correctQsoCount, 4);
        expect(summary.counts.totalRecordCount, 0);
        expect(summary.counts.errorRecordCount, 0);
        expect(summary.counts.markedRecordCount, 0);
        expect(summary.counts.hasDetails, isFalse);

        final decoded = decodePracticeReview(entry.reviewJson);
        expect(decoded?.ranked?.verdict.status, 'verified');
        expect(decoded?.ranked?.score.verifiedQsoCount, 4);
        expect(decoded?.ranked?.pack.packHash, 'abc123');
        expect(await detailStore.recentReviewable(), isNull);
      },
    );

    test(
      'saveSummaryOnlyRun derives error count and clamps negatives',
      () async {
        final store = PracticeRunSettlementStore(database);
        await store.saveSummaryOnlyRun(
          _review('run-errors', qsoCount: 5, correctCount: 2),
        );
        await store.saveSummaryOnlyRun(_review('run-clamped', correctCount: 5));

        final detailStore = PracticeRunDetailStore(database);
        final withErrors = await detailStore.findEntry('run-errors');
        final clamped = await detailStore.findEntry('run-clamped');
        expect(withErrors?.summary.counts.errorRecordCount, 3);
        expect(clamped?.summary.counts.errorRecordCount, 0);
      },
    );

    test('saveSummaryOnlyRun ignores blank run ids', () async {
      await PracticeRunSettlementStore(database)
          .saveSummaryOnlyRun(_review('   ', qsoCount: 3, correctCount: 3));

      expect(await database.select(database.practiceRunTable).get(), isEmpty);
    });

    test(
      'saveSummaryOnlyRun upserts idempotently for the same run id',
      () async {
        final store = PracticeRunSettlementStore(database);
        await store.saveSummaryOnlyRun(_review('ranked-1', correctCount: 2));
        await store.saveSummaryOnlyRun(
          _review('ranked-1', qsoCount: 6, correctCount: 5),
        );

        final rows = await database.select(database.practiceRunTable).get();
        expect(rows, hasLength(1));
        expect(rows.single.effectiveQsoCount, 6);
        expect(rows.single.correctQsoCount, 5);
        expect(rows.single.errorRecordCount, 1);
      },
    );
  });

  group('PracticeRunMarkStore', () {
    test('setMarked writes the row and refreshes the catalogue', () async {
      await _insertRun(database, runId: 'run-1');
      final qsoId = await _insertQso(database, runId: 'run-1');
      final store = PracticeRunMarkStore(database);

      expect(
        await store.setMarked(runId: 'run-1', qsoId: qsoId, marked: true),
        isTrue,
      );
      await PracticeRunMarkStore.waitForPendingWrites();

      final qso = await database.select(database.qsoTable).getSingle();
      expect(qso.isMarked, isTrue);
      final run = await database.select(database.practiceRunTable).getSingle();
      expect(run.markedRecordCount, 1);
    });

    test('setMarked reports a missing row', () async {
      final store = PracticeRunMarkStore(database);

      expect(
        await store.setMarked(runId: 'run-1', qsoId: 99, marked: true),
        isFalse,
      );
      await PracticeRunMarkStore.waitForPendingWrites();
    });
  });
}
