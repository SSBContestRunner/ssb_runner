import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/new/run_plan_resolver.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Reads and writes the event log and the QSO rows of one run.
///
/// The run-start header is written when a run begins but must not delay the
/// first question, so it stays pending here and is awaited before any later
/// event write: the log order never changes and no row overtakes its header.
class ContestRunRecords {
  new(this._database);

  final AppDatabase _database;
  Future<void>? _pendingHeader;

  /// Starts the header write and hands it back without awaiting it.
  Future<void> startHeader(String runId, RecordedRunHeader header) {
    final write = _insertHeader(runId, header);
    _pendingHeader = write;
    return write;
  }

  /// Awaits the pending run-start header, if there is one.
  Future<void> flushHeader() async {
    final pending = _pendingHeader;
    if (pending == null) {
      return;
    }
    await pending;
    _pendingHeader = null;
  }

  /// Appends every event of the finished run in one transaction.
  ///
  /// Returns false when the write failed, so an update install can refuse to
  /// exit instead of silently losing the run.
  Future<bool> persistEvents(
    String runId,
    List<TrainingRunEvent> events,
  ) async {
    if (events.isEmpty) {
      return true;
    }
    // Preserve the original ordering: run-start is always the first row.
    final createdAtUtc = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      await flushHeader();
      await _database.transaction(() async {
        for (final event in events) {
          await _database
              .into(_database.eventLogTable)
              .insert(
                EventLogTableCompanion.insert(
                  runId: runId,
                  elapsedMs: event.elapsedMs,
                  eventType: event.type,
                  payload: jsonEncode(event.toJson()),
                  createdAtUtc: createdAtUtc,
                ),
              );
        }
      });
      return true;
    } on Object catch (error, stackTrace) {
      log.error(
        'failed to persist training event log',
        tag: 'contest',
        error: CaughtError(error, stackTrace),
      );
      return false;
    }
  }

  /// Loads a recording's answers and, when present, its run-start header.
  /// The header is parsed from the same event log with no schema change.
  Future<ReplayLog> loadRunLog(String runId) async {
    final rows =
        await (_database.eventLogTable.select()
              ..where((row) => row.runId.equals(runId))
              ..orderBy([(row) => OrderingTerm.asc(row.id)]))
            .get();
    final answers = <TrainingRunEvent>[];
    RecordedRunHeader? header;
    for (final row in rows) {
      final json = jsonDecode(row.payload) as Map<String, Object?>;
      if (row.eventType == 'run-start') {
        header ??= RecordedRunHeader.fromJson(json);
      } else {
        answers.add(TrainingRunEvent.fromJson(json));
      }
    }
    return ReplayLog(answers: answers, header: header);
  }

  /// QSOs logged for [runId] after de-duplication.
  Future<int> countQso(String runId) async {
    final qsos =
        await (_database.qsoTable.select()
              ..where((row) => row.runId.equals(runId)))
            .get();
    return uniqueQsos(qsos).length;
  }

  /// Most recent [limit] contact times of [runId], oldest first.
  Future<List<int>> recentQsoTimes(String runId, {int limit = 6}) async {
    final qsos =
        await (_database.qsoTable.select()
              ..where((row) => row.runId.equals(runId))
              ..orderBy([(row) => OrderingTerm.asc(row.utcInSeconds)]))
            .get();
    return uniqueQsos(qsos)
        .map((qso) => qso.utcInSeconds)
        .toList()
        .reversed
        .take(limit)
        .toList()
        .reversed
        .toList();
  }

  /// Writes the self-describing header as the first event of a new run. A
  /// failure is downgraded to a warning: it must never block a session.
  Future<void> _insertHeader(String runId, RecordedRunHeader header) async {
    try {
      await _database
          .into(_database.eventLogTable)
          .insert(
            EventLogTableCompanion.insert(
              runId: runId,
              elapsedMs: 0,
              eventType: 'run-start',
              payload: jsonEncode(header.toJson()),
              createdAtUtc: DateTime.now().toUtc().millisecondsSinceEpoch,
            ),
          );
    } on Object catch (error, stackTrace) {
      log
        ..warn(
          'failed to persist the run-start header',
          tag: 'contest',
          fields: {'runId': runId, 'contestId': header.session.contestId},
        )
        ..error(
          'failed to persist the run-start header',
          tag: 'contest',
          error: CaughtError(error, stackTrace),
        );
    }
  }
}
