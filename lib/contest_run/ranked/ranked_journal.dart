import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';
import 'package:ssb_runner/db/app_database.dart';

/// Persists the served/answer/finish timeline of one ranked run.
///
/// Rows live in the existing event log under `ranked.*` event types so the
/// practice QSO and replay tables keep their original meaning. They are
/// excluded from history backups and cleared once the run reaches a terminal
/// state.
class RankedJournal {
  new(this._database, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _database;
  final DateTime Function() _clock;

  Future<void> served({required String runId, required RankedServed event}) =>
      _append(
        runId: runId,
        atMs: event.atMs,
        eventType: rankedServedEventType,
        payload: {'ordinal': event.ordinal, 'atMs': event.atMs},
      );

  Future<void> answer({required String runId, required RankedAnswer event}) =>
      _append(
        runId: runId,
        atMs: event.atMs,
        eventType: rankedAnswerEventType,
        payload: {
          'ordinal': event.ordinal,
          'atMs': event.atMs,
          'callsign': event.callsign,
          'exchange': event.exchange,
        },
      );

  Future<void> finish({required String runId, required int finishedAtMs}) =>
      _append(
        runId: runId,
        atMs: finishedAtMs,
        eventType: rankedFinishEventType,
        payload: {'finishedAtMs': finishedAtMs},
      );

  /// Loads the draft journal of [runId], or null when nothing was recorded.
  Future<RankedDraftJournal?> load(String runId) async {
    final rows =
        await (_database.select(_database.eventLogTable)
              ..where((row) => row.runId.equals(runId))
              ..orderBy([(row) => OrderingTerm.asc(row.id)]))
            .get();
    final ranked = [
      for (final row in rows)
        if (isRankedJournalEventType(row.eventType)) row,
    ];
    if (ranked.isEmpty) {
      return null;
    }
    final builder = _DraftBuilder(runId);
    ranked.forEach(builder.add);
    return builder.build();
  }

  /// Removes every journal row of [runId] after a terminal outcome.
  Future<int> clear(String runId) => (_database.delete(
    _database.eventLogTable,
  )..where((row) => row.runId.equals(runId))).go();

  Future<void> _append({
    required String runId,
    required int atMs,
    required String eventType,
    required Map<String, Object> payload,
  }) async {
    await _database
        .into(_database.eventLogTable)
        .insert(
          EventLogTableCompanion.insert(
            runId: runId,
            elapsedMs: atMs,
            eventType: eventType,
            payload: jsonEncode(payload),
            createdAtUtc: _clock().toUtc().millisecondsSinceEpoch,
          ),
        );
  }
}

/// Accumulates journal rows in ordinal order while decoding them strictly.
class _DraftBuilder {
  new(this.runId);

  final String runId;
  final List<RankedServed> served = [];
  final List<RankedAnswer> answers = [];
  int? finishedAtMs;

  void add(EventLogTableData row) {
    final payload = jsonDecode(row.payload) as Map<String, Object?>;
    switch (row.eventType) {
      case rankedServedEventType:
        served.add(
          RankedServed(
            ordinal: payload['ordinal']! as int,
            atMs: payload['atMs']! as int,
          ),
        );
      case rankedAnswerEventType:
        answers.add(
          RankedAnswer(
            ordinal: payload['ordinal']! as int,
            atMs: payload['atMs']! as int,
            callsign: payload['callsign']! as String,
            exchange: payload['exchange']! as String,
          ),
        );
      case rankedFinishEventType:
        finishedAtMs = payload['finishedAtMs']! as int;
      default:
        break;
    }
  }

  RankedDraftJournal build() {
    served.sort((a, b) => a.ordinal.compareTo(b.ordinal));
    answers.sort((a, b) => a.ordinal.compareTo(b.ordinal));
    return RankedDraftJournal(
      runId: runId,
      served: List.unmodifiable(served),
      answers: List.unmodifiable(answers),
      finishedAtMs: finishedAtMs,
    );
  }
}
