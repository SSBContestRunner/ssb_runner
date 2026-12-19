import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/history_backup.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

Map<String, Object?> _minimalBackup({
  int schemaVersion = 7,
  String format = 'ssb-runner-history',
  Map<String, int>? counts,
}) {
  return <String, Object?>{
    'format': format,
    'formatVersion': 1,
    'schemaVersion': schemaVersion,
    'appVersion': '0.3.0',
    'buildNumber': '300001',
    'exportedAt': DateTime.utc(2026, 11, 10).toIso8601String(),
    'counts':
        counts ?? <String, int>{'qso': 0, 'eventLog': 0, 'sessionReview': 0},
    'qso': <Object?>[],
    'eventLog': <Object?>[],
    'sessionReviews': <Object?>[],
  };
}

TrainingRunReview _review() {
  final metadata = TrainingRunMetadata(
    session: TrainingSession(
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX SSB',
      modeId: TrainingMode.run.id,
      difficultyId: TrainingDifficulty.standard.id,
    ),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 7, audioSeed: 7),
    ),
    start: TrainingRunStart(
      runId: 'run-1',
      startedAt: DateTime.utc(2026, 11, 10, 10),
    ),
  );
  return TrainingRunReview.fromQsos(
    metadata: metadata,
    qsos: const <QsoTableData>[],
    score: 0,
    timing: TrainingRunTiming(endedAt: DateTime.now().toUtc()),
  );
}

void main() {
  test('history backup round-trips rows and session reviews', () async {
    final source = AppDatabase(NativeDatabase.memory());
    addTearDown(source.close);

    await source
        .into(source.qsoTable)
        .insert(
          QsoTableCompanion.insert(
            id: const Value(7),
            utcInSeconds: 12,
            runId: 'run-1',
            stationCallsign: 'MYCALL',
            callsign: 'K1ABC',
            callsignCorrect: 'K1ABC',
            exchange: '001',
            exchangeCorrect: '001',
            accentDir: const Value('US'),
            phonicType: const Value('standard'),
            isMarked: const Value(true),
            exchangeReadText: const Value('zero zero one'),
          ),
        );
    await source
        .into(source.eventLogTable)
        .insert(
          EventLogTableCompanion.insert(
            id: const Value(3),
            runId: 'run-1',
            elapsedMs: 100,
            eventType: 'answer',
            payload: '{"callsign":"K1ABC"}',
            createdAtUtc: 1234,
          ),
        );

    final exported = await createHistoryBackup(
      source,
      sessionReviews: <TrainingRunReview>[_review()],
      appVersion: '0.3.0',
      buildNumber: '300001',
    );
    expect(exported.qsoCount, 1);
    expect(exported.eventCount, 1);

    final parsed = parseHistoryBackup(exported.bytes);
    expect(parsed.qsoCount, 1);
    expect(parsed.eventCount, 1);
    expect(parsed.practiceRunCount, 1);
    expect(parsed.sessionReviewCount, 1);
    expect(parsed.qsos.single.callsign, 'K1ABC');
    expect(parsed.qsos.single.accentDir, 'US');
    expect(parsed.qsos.single.isMarked, isTrue);
    expect(parsed.qsos.single.exchangeReadText, 'zero zero one');
    expect(parsed.events.single.runId, 'run-1');

    final target = AppDatabase(NativeDatabase.memory());
    addTearDown(target.close);
    List<TrainingRunReview>? restoredReviews;

    await restoreHistoryBackup(
      target,
      parsed,
      replaceSessionHistory: (reviews) async {
        restoredReviews = reviews;
      },
    );

    final qsos = await target.qsoTable.select().get();
    expect(qsos.single.id, 7);
    expect(qsos.single.callsign, 'K1ABC');
    expect(qsos.single.isMarked, isTrue);
    expect(qsos.single.exchangeReadText, 'zero zero one');
    final events = await target.eventLogTable.select().get();
    expect(events.single.id, 3);
    expect(events.single.eventType, 'answer');
    expect(restoredReviews, hasLength(1));
    expect(restoredReviews!.single.metadata.runId, 'run-1');
  });

  test('restore replaces existing history instead of appending', () async {
    final target = AppDatabase(NativeDatabase.memory());
    addTearDown(target.close);

    await target
        .into(target.qsoTable)
        .insert(
          QsoTableCompanion.insert(
            utcInSeconds: 1,
            runId: 'old-run',
            stationCallsign: 'MYCALL',
            callsign: 'OLD',
            callsignCorrect: 'OLD',
            exchange: '1',
            exchangeCorrect: '1',
          ),
        );

    final backup = parseHistoryBackup(
      utf8.encode(jsonEncode(_minimalBackup())),
    );
    await restoreHistoryBackup(
      target,
      backup,
      replaceSessionHistory: (_) async {},
    );

    expect(await target.qsoTable.select().get(), isEmpty);
  });

  test('raw JSON backups are accepted', () {
    final backup = parseHistoryBackup(
      utf8.encode(jsonEncode(_minimalBackup())),
    );
    expect(backup.schemaVersion, 7);
    expect(backup.qsoCount, 0);
  });

  test('rejects a backup written by a newer schema', () {
    expect(
      () => parseHistoryBackup(
        utf8.encode(jsonEncode(_minimalBackup(schemaVersion: 99))),
      ),
      throwsA(
        isA<HistoryBackupException>().having(
          (error) => error.createdByNewerVersion,
          'createdByNewerVersion',
          isTrue,
        ),
      ),
    );
  });

  test('rejects an unknown format and a count mismatch', () {
    expect(
      () => parseHistoryBackup(
        utf8.encode(jsonEncode(_minimalBackup(format: 'something-else'))),
      ),
      throwsA(isA<HistoryBackupException>()),
    );
    expect(
      () => parseHistoryBackup(
        utf8.encode(
          jsonEncode(
            _minimalBackup(
              counts: <String, int>{
                'qso': 3,
                'eventLog': 0,
                'sessionReview': 0,
              },
            ),
          ),
        ),
      ),
      throwsA(isA<HistoryBackupException>()),
    );
  });

  test('rejects garbage instead of writing a partial history', () {
    expect(
      () => parseHistoryBackup(utf8.encode('not a backup')),
      throwsA(isA<HistoryBackupException>()),
    );
    expect(
      () => parseHistoryBackup(const <int>[0x50, 0x4B, 0x03, 0x04, 0x00]),
      throwsA(isA<HistoryBackupException>()),
    );
  });

  test('the exception message is what the UI shows', () {
    expect(const HistoryBackupException('empty file').toString(), 'empty file');
  });

  group('rejects malformed row values', () {
    List<int> encodeWith(Map<String, Object?> overrides) => utf8.encode(
      jsonEncode(<String, Object?>{..._minimalBackup(), ...overrides}),
    );

    test('a row that is not an object is reported with its index', () {
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{
            'qso': <Object?>['not-an-object'],
          }),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'qso[0] is not an object',
          ),
        ),
      );
    });

    test('an out-of-range number is rejected as a non-integer', () {
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{
            'qso': <Object?>[_qsoJson(id: 1e100)],
          }),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'qso[0].id is not an integer',
          ),
        ),
      );
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{
            'eventLog': <Object?>[
              <String, Object?>{
                'id': 1,
                'runId': 'run-1',
                'elapsedMs': 1e100,
                'eventType': 'answer',
                'payload': '{}',
                'createdAtUtc': 0,
              },
            ],
          }),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'eventLog[0].elapsedMs is not an integer',
          ),
        ),
      );
    });

    test('a non-list row collection is rejected by name', () {
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{'qso': <String, Object?>{}}),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'qso is not a list',
          ),
        ),
      );
    });

    test(
      'whole doubles are accepted as integers and fractions are rejected',
      () {
        expect(
          parseHistoryBackup(
            encodeWith(<String, Object?>{'schemaVersion': 7.0}),
          ).schemaVersion,
          7,
        );
        expect(
          () => parseHistoryBackup(
            encodeWith(<String, Object?>{'schemaVersion': 7.5}),
          ),
          throwsA(
            isA<HistoryBackupException>().having(
              (error) => error.message,
              'message',
              'schemaVersion is not an integer',
            ),
          ),
        );
      },
    );

    test('a non-positive id is rejected', () {
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{
            'qso': <Object?>[_qsoJson(id: 0)],
          }),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'qso[0].id must be positive',
          ),
        ),
      );
    });

    test('a non-string timestamp and an unparsable one are rejected', () {
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{'exportedAt': 123}),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'exportedAt is not a string',
          ),
        ),
      );
      expect(
        () => parseHistoryBackup(
          encodeWith(<String, Object?>{'exportedAt': 'not-a-timestamp'}),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'exportedAt is not a timestamp',
          ),
        ),
      );
    });

    test('duplicate ids in one table are rejected', () {
      final payload = <String, Object?>{
        ..._minimalBackup(),
        'qso': <Object?>[_qsoJson(), _qsoJson()],
      }..remove('counts');
      expect(
        () => parseHistoryBackup(utf8.encode(jsonEncode(payload))),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            'qso contains duplicate ids',
          ),
        ),
      );
    });
  });

  group('v2 catalogue validation', () {
    List<int> encodeV2({
      List<Object?> qsos = const <Object?>[],
      List<Object?> runs = const <Object?>[],
      Map<String, int>? counts,
    }) => utf8.encode(
      jsonEncode(<String, Object?>{
        ..._minimalBackup(schemaVersion: 8, counts: counts),
        'formatVersion': 2,
        'qso': qsos,
        'practiceRuns': runs,
        'sessionReviews': <Object?>[],
      }),
    );

    Map<String, Object?> runJson({
      String runId = 'run-1',
      String source = 'qso',
      String? reviewJson,
      num effective = 0,
    }) => <String, Object?>{
      'runId': runId,
      'summarySource': source,
      'reviewJson': reviewJson,
      'effectiveQsoCount': effective,
      'correctQsoCount': 0,
      'totalRecordCount': 0,
      'errorRecordCount': 0,
      'markedRecordCount': 0,
    };

    test('accepts a v2 catalogue with marks and exchange text', () {
      final backup = parseHistoryBackup(
        encodeV2(
          qsos: <Object?>[
            <String, Object?>{
              ..._qsoJson(),
              'isMarked': true,
              'exchangeReadText': 'zero zero one',
            },
          ],
          runs: <Object?>[runJson(effective: 1)],
          counts: <String, int>{
            'qso': 1,
            'eventLog': 0,
            'practiceRun': 1,
            'sessionReview': 0,
          },
        ),
      );

      expect(backup.practiceRunCount, 1);
      expect(backup.qsos.single.isMarked, isTrue);
      expect(backup.qsos.single.exchangeReadText, 'zero zero one');
      expect(backup.catalog.single.summarySource, 'qso');
    });

    test('rejects a QSO that references an unknown run', () {
      expect(
        () => parseHistoryBackup(
          encodeV2(
            qsos: <Object?>[_qsoJson()],
            runs: <Object?>[runJson(runId: 'other')],
          ),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            contains('unknown run'),
          ),
        ),
      );
    });

    test('rejects an unknown catalogue source', () {
      expect(
        () => parseHistoryBackup(
          encodeV2(runs: <Object?>[runJson(source: 'bogus')]),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            contains('summarySource is unknown'),
          ),
        ),
      );
    });

    test('rejects an unreadable review snapshot', () {
      expect(
        () => parseHistoryBackup(
          encodeV2(runs: <Object?>[runJson(reviewJson: 'not json')]),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            contains('reviewJson is not a review'),
          ),
        ),
      );
    });

    test('rejects negative catalogue counts', () {
      expect(
        () => parseHistoryBackup(
          encodeV2(runs: <Object?>[runJson(effective: -1)]),
        ),
        throwsA(
          isA<HistoryBackupException>().having(
            (error) => error.message,
            'message',
            contains('must not be negative'),
          ),
        ),
      );
    });
  });
}

Map<String, Object?> _qsoJson({num id = 1}) => <String, Object?>{
  'id': id,
  'utcInSeconds': 0,
  'runId': 'run-1',
  'stationCallsign': 'K1ABC',
  'callsign': 'DL1ABC',
  'callsignCorrect': 'DL1ABC',
  'exchange': '001',
  'exchangeCorrect': '001',
};
