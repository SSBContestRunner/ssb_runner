import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/listening_review_queries.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/training/listening_review/practice_run_legacy_builder.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

part 'history_backup_codec.dart';
part 'history_backup_json.dart';

const String _format = 'ssb-runner-history';
const int _formatVersion = 2;
const String _historyEntryName = 'history.json';

/// Oldest schema a backup may come from. v2 is the first version with the
/// training event log, which replay needs.
const int _minSupportedSchemaVersion = 2;

/// Raised when a file is not a backup this build can import.
class HistoryBackupException implements Exception {
  const new(this.message, {this.createdByNewerVersion = false});

  final String message;

  /// True when the file is well-formed but written by a newer build.
  final bool createdByNewerVersion;

  @override
  String toString() => message;
}

/// In-memory backup produced for the save dialog.
class HistoryBackupExport {
  const new({
    required this.fileName,
    required this.bytes,
    required this.qsoCount,
    required this.eventCount,
  });

  final String fileName;
  final List<int> bytes;
  final int qsoCount;
  final int eventCount;
}

/// Validated contents of a history backup.
class HistoryBackup {
  const new({
    required this.metadata,
    required this.qsos,
    required this.events,
    required this.catalog,
  });

  final ({
    int schemaVersion,
    String appVersion,
    String buildNumber,
    DateTime exportedAt,
  })
  metadata;

  final List<QsoTableData> qsos;
  final List<EventLogTableData> events;
  final List<PracticeRunTableData> catalog;

  int get schemaVersion => metadata.schemaVersion;
  String get appVersion => metadata.appVersion;
  String get buildNumber => metadata.buildNumber;
  DateTime get exportedAt => metadata.exportedAt;

  int get qsoCount => qsos.length;
  int get eventCount => events.length;
  int get practiceRunCount => catalog.length;
  int get sessionReviewCount =>
      catalog.where((row) => row.reviewJson != null).length;

  /// Snapshot reviews restored from the catalogue, newest-data first.
  List<TrainingRunReview> get sessionReviews => [
    for (final row in catalog) ?decodeStoredReview(row.reviewJson),
  ];
}

/// Replaces the database rows and the session list with [backup].
///
/// The prefix table is a cache rebuilt from the bundled cty data, so it is
/// cleared instead of restored.
Future<void> restoreHistoryBackup(
  AppDatabase database,
  HistoryBackup backup, {
  required Future<void> Function(List<TrainingRunReview>) replaceSessionHistory,
}) async {
  final eventRows = _restorableEvents(backup.events);
  await database.transaction(() async {
    await database.delete(database.qsoTable).go();
    await database.delete(database.eventLogTable).go();
    await database.delete(database.prefixTable).go();
    await database.delete(database.practiceRunTable).go();

    await database.batch((batch) {
      batch
        ..insertAll(database.practiceRunTable, [
          for (final row in backup.catalog)
            listeningReviewCompanionFromData(row),
        ])
        ..insertAll(database.qsoTable, [
          for (final row in backup.qsos) _qsoCompanion(row),
        ])
        ..insertAll(database.eventLogTable, eventRows);
    });
    await PracticeRunWriteStore(database).refreshAllCounts();
  });

  await replaceSessionHistory(backup.sessionReviews.take(30).toList());
}

/// Event rows a restore may write: local ranked drafts are process-local and
/// must never be restored from a backup.
List<EventLogTableCompanion> _restorableEvents(
  List<EventLogTableData> events,
) => [
  for (final row in events)
    if (!isRankedJournalEventType(row.eventType))
      EventLogTableCompanion.insert(
        id: Value(row.id),
        runId: row.runId,
        elapsedMs: row.elapsedMs,
        eventType: row.eventType,
        payload: row.payload,
        createdAtUtc: row.createdAtUtc,
      ),
];

QsoTableCompanion _qsoCompanion(QsoTableData row) => QsoTableCompanion.insert(
  id: Value(row.id),
  utcInSeconds: row.utcInSeconds,
  runId: row.runId,
  stationCallsign: row.stationCallsign,
  callsign: row.callsign,
  callsignCorrect: row.callsignCorrect,
  exchange: row.exchange,
  exchangeCorrect: row.exchangeCorrect,
  accentDir: Value(row.accentDir),
  phonicType: Value(row.phonicType),
  callPhonicDirs: Value(row.callPhonicDirs),
  exchangePhonicDirs: Value(row.exchangePhonicDirs),
  isMarked: Value(row.isMarked),
  exchangeReadText: Value(row.exchangeReadText),
);
