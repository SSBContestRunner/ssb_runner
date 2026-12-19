import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/history_backup.dart';

void main() {
  late AppDatabase database;
  late RankedJournal journal;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    journal = RankedJournal(
      database,
      clock: () => DateTime.utc(2026, 12, 19, 10),
    );
  });

  tearDown(() => database.close());

  test('records served, answers and the finish in ordinal order', () async {
    await journal.served(
      runId: 'run-1',
      event: const RankedServed(ordinal: 1, atMs: 3000),
    );
    await journal.served(
      runId: 'run-1',
      event: const RankedServed(ordinal: 0, atMs: 1200),
    );
    await journal.answer(
      runId: 'run-1',
      event: const RankedAnswer(
        ordinal: 0,
        atMs: 1800,
        callsign: 'ja1abc',
        exchange: '001',
      ),
    );
    await journal.finish(runId: 'run-1', finishedAtMs: 1800000);

    final draft = await journal.load('run-1');

    expect(draft, isNotNull);
    expect(draft!.runId, 'run-1');
    expect(draft.served.map((event) => event.ordinal), [0, 1]);
    expect(draft.served.first.atMs, 1200);
    expect(draft.answers, hasLength(1));
    expect(draft.answers.single.callsign, 'ja1abc');
    expect(draft.answers.single.exchange, '001');
    expect(draft.finishedAtMs, 1800000);
    expect(draft.isFinished, isTrue);
    expect(draft.lastOrdinal, '1');
  });

  test('empty or unrelated runs have no draft journal', () async {
    expect(await journal.load('missing'), isNull);
    await database
        .into(database.eventLogTable)
        .insert(
          EventLogTableCompanion.insert(
            runId: 'practice',
            elapsedMs: 0,
            eventType: 'answer',
            payload: '{}',
            createdAtUtc: 0,
          ),
        );

    final practice = await journal.load('practice');
    expect(practice, isNull);
    expect(isRankedJournalEventType('answer'), isFalse);
    expect(isRankedJournalEventType(rankedServedEventType), isTrue);
  });

  test(
    'an unfinished draft reports no finish and ignores unknown rows',
    () async {
      await journal.served(
        runId: 'run-2',
        event: const RankedServed(ordinal: 0, atMs: 500),
      );
      await database
          .into(database.eventLogTable)
          .insert(
            EventLogTableCompanion.insert(
              runId: 'run-2',
              elapsedMs: 0,
              eventType: 'ranked.other',
              payload: '{}',
              createdAtUtc: 0,
            ),
          );

      final draft = await journal.load('run-2');

      expect(draft!.isFinished, isFalse);
      expect(draft.answers, isEmpty);
      expect(draft.hasServed, isTrue);
      expect(draft.finishedAtMs, isNull);
    },
  );

  test('clear removes every ranked row of the run only', () async {
    await journal.served(
      runId: 'run-1',
      event: const RankedServed(ordinal: 0, atMs: 100),
    );
    await journal.served(
      runId: 'run-2',
      event: const RankedServed(ordinal: 0, atMs: 100),
    );

    expect(await journal.clear('run-1'), 1);
    expect(await journal.load('run-1'), isNull);
    expect(await journal.load('run-2'), isNotNull);
  });

  test('history backup excludes local ranked journal rows', () async {
    await journal.served(
      runId: 'run-1',
      event: const RankedServed(ordinal: 0, atMs: 100),
    );
    await database
        .into(database.eventLogTable)
        .insert(
          EventLogTableCompanion.insert(
            runId: 'practice',
            elapsedMs: 5,
            eventType: 'answer',
            payload: '{}',
            createdAtUtc: 0,
          ),
        );

    final backup = await createHistoryBackup(
      database,
      sessionReviews: const [],
      appVersion: '0.5.0',
      buildNumber: '1',
    );
    final parsed = parseHistoryBackup(backup.bytes);

    expect(backup.eventCount, 1);
    expect(parsed.events, hasLength(1));
    expect(parsed.events.single.eventType, 'answer');
  });

  test('backup import drops ranked rows from a crafted file', () async {
    final raw = <String, Object?>{
      'format': 'ssb-runner-history',
      'formatVersion': 1,
      'schemaVersion': 7,
      'appVersion': '0.4.0',
      'buildNumber': '1',
      'exportedAt': DateTime.utc(2026, 12, 19).toIso8601String(),
      'counts': {'qso': 0, 'eventLog': 1, 'sessionReview': 0},
      'qso': <Object?>[],
      'eventLog': [
        <String, Object?>{
          'id': 1,
          'runId': 'run-1',
          'elapsedMs': 100,
          'eventType': rankedServedEventType,
          'payload': '{"ordinal":0,"atMs":100}',
          'createdAtUtc': 0,
        },
      ],
      'sessionReviews': <Object?>[],
    };
    final parsed = parseHistoryBackup(utf8.encode(jsonEncode(raw)));
    final target = AppDatabase(NativeDatabase.memory());
    addTearDown(target.close);

    await restoreHistoryBackup(
      target,
      parsed,
      replaceSessionHistory: (_) async {},
    );

    expect(parsed.eventCount, 1);
    expect(await target.select(target.eventLogTable).get(), isEmpty);
  });
}
