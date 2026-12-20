import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/listening_review/listening_review_migration_service.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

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
    score: TrainingRunScore(score: 0, qsoCount: 1, correctCount: 1),
    errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 11, 10, 11)),
);

Future<void> _insertQso(AppDatabase database, String runId) async {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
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
  });

  tearDown(() => database.close());

  test('the progress fraction is complete when nothing is queued', () {
    expect(
      const ListeningReviewMigrationProgress(processed: 0, total: 0).fraction,
      1,
    );
    expect(
      const ListeningReviewMigrationProgress(processed: 1, total: 4).fraction,
      0.25,
    );
  });

  test('a finished migration reports completion and does nothing', () async {
    settings.listeningReviewMigrationCompleted = true;
    final progress = <ListeningReviewMigrationProgress>[];

    await ListeningReviewMigrationService(
      database: database,
      settings: settings,
    ).run(onProgress: progress.add);

    expect(progress.single.done, isTrue);
    expect(progress.single.total, 0);
    expect(await database.select(database.practiceRunTable).get(), isEmpty);
  });

  test('reviews and row-only runs are imported once', () async {
    await settings.saveSessionReview(_review('run-1'));
    await settings.saveSessionReview(_review('run-2'));
    await _insertQso(database, 'run-1');
    await _insertQso(database, 'run-3');
    await _insertQso(database, '  ');
    final progress = <ListeningReviewMigrationProgress>[];

    await ListeningReviewMigrationService(
      database: database,
      settings: settings,
    ).run(onProgress: progress.add);

    final rows = await database.select(database.practiceRunTable).get();
    expect(rows.map((row) => row.runId).toSet(), {'run-1', 'run-2', 'run-3'});
    expect(
      rows.firstWhere((row) => row.runId == 'run-1').summarySource,
      'review',
    );
    expect(rows.firstWhere((row) => row.runId == 'run-3').summarySource, 'qso');
    expect(progress.first.processed, 0);
    expect(progress.last.done, isTrue);
    expect(progress.last.processed, progress.last.total);
    expect(settings.listeningReviewMigrationCompleted, isTrue);

    await ListeningReviewMigrationService(
      database: database,
      settings: settings,
    ).run();
    expect(
      await database.select(database.practiceRunTable).get(),
      hasLength(3),
    );
  });

  test('a run already in the catalogue is left alone', () async {
    await settings.saveSessionReview(_review('run-1'));
    await _insertQso(database, 'run-1');
    await database
        .into(database.practiceRunTable)
        .insert(
          PracticeRunTableCompanion.insert(
            runId: 'run-1',
            summarySource: 'review',
            totalRecordCount: const Value(42),
          ),
        );

    await ListeningReviewMigrationService(
      database: database,
      settings: settings,
    ).run();

    final row = await database.select(database.practiceRunTable).getSingle();
    expect(row.totalRecordCount, 42);
  });

  test('a failing import is rethrown and stays retryable', () async {
    await prefs.setStringList('setting_session_history', const ['not json']);

    await expectLater(
      ListeningReviewMigrationService(
        database: database,
        settings: settings,
      ).run(),
      throwsA(isA<Object>()),
    );
    expect(settings.listeningReviewMigrationCompleted, isFalse);
  });

  test('backfillLegacyHistory rebuilds the catalogue from raw rows', () async {
    final qsos = [
      const QsoTableData(
        id: 1,
        utcInSeconds: 0,
        runId: 'run-1',
        stationCallsign: 'MYCALL',
        callsign: 'A1AAA',
        callsignCorrect: 'A1AAA',
        exchange: '001',
        exchangeCorrect: '001',
        isMarked: true,
      ),
    ];

    await backfillLegacyHistory(
      database,
      qsos: qsos,
      events: const [],
      reviews: [_review('run-1')],
    );

    final row = await database.select(database.practiceRunTable).getSingle();
    expect(row.runId, 'run-1');
    expect(row.summarySource, 'review');
    expect(row.totalRecordCount, 1);
    expect(row.markedRecordCount, 1);
  });
}
