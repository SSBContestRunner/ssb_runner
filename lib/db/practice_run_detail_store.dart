import 'package:drift/drift.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/listening_review_queries.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/db/table/practice_run_table.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Detail, adjacency and legacy-review reads of the catalogue.
class PracticeRunDetailStore {
  const new(this.database);

  final AppDatabase database;

  Future<PracticeRunEntry?> findEntry(String runId) async {
    final row = await _findRow(runId);
    if (row == null) return null;
    return PracticeRunEntry(
      summary: listeningReviewSummaryFromRow(row),
      reviewJson: row.reviewJson,
    );
  }

  /// Most recent run that actually has QSO detail rows.
  Future<PracticeRunSummary?> recentReviewable() async {
    final rows =
        await (database.select(database.practiceRunTable)
              ..where((row) => row.totalRecordCount.isBiggerThanValue(0))
              ..orderBy([
                (row) => OrderingTerm.asc(row.startedAtUtc.isNull()),
                (row) => OrderingTerm.desc(row.startedAtUtc),
                (row) => OrderingTerm.desc(row.runId),
              ])
              ..limit(1))
            .get();
    return rows.isEmpty ? null : listeningReviewSummaryFromRow(rows.single);
  }

  Future<List<PracticeRunEntry>> recentReviewEntries({int limit = 30}) async {
    final rows =
        await (database.select(database.practiceRunTable)
              ..where((row) => row.reviewJson.isNotNull())
              ..orderBy([
                (row) => OrderingTerm.asc(row.startedAtUtc.isNull()),
                (row) => OrderingTerm.desc(row.startedAtUtc),
                (row) => OrderingTerm.desc(row.runId),
              ])
              ..limit(limit))
            .get();
    return [
      for (final row in rows)
        PracticeRunEntry(
          summary: listeningReviewSummaryFromRow(row),
          reviewJson: row.reviewJson,
        ),
    ];
  }

  /// Entries with a complete snapshot for the settings history dialog.
  Future<List<PracticeRunEntry>> recentEntries({int limit = 100}) async {
    final rows =
        await (database.select(database.practiceRunTable)
              ..where((row) => row.reviewJson.isNotNull())
              ..orderBy([
                (row) => OrderingTerm.asc(row.startedAtUtc.isNull()),
                (row) => OrderingTerm.desc(row.startedAtUtc),
                (row) => OrderingTerm.desc(row.runId),
              ])
              ..limit(limit))
            .get();
    return [
      for (final row in rows)
        PracticeRunEntry(
          summary: listeningReviewSummaryFromRow(row),
          reviewJson: row.reviewJson,
        ),
    ];
  }

  /// Adjacent rows in the same filtered ordering used by the history list.
  Future<({String? earlier, String? newer})> neighbors(
    String runId,
    PracticeRunFilter filter,
  ) async {
    final current = await _findRow(runId);
    if (current == null) return (earlier: null, newer: null);
    final earlier = await _neighbor(current, filter, newer: false);
    final newer = await _neighbor(current, filter, newer: true);
    return (earlier: earlier?.runId, newer: newer?.runId);
  }

  Future<bool> hasReviewableRuns() async => (await recentReviewable()) != null;

  Future<int> countCompleted() async {
    final query = database.selectOnly(database.practiceRunTable)
      ..addColumns([database.practiceRunTable.runId.count()])
      ..where(database.practiceRunTable.reviewJson.isNotNull());
    final row = await query.getSingle();
    return row.read<int>(database.practiceRunTable.runId.count()) ?? 0;
  }

  Future<PracticeRunTableData?> _findRow(String runId) => (database.select(
    database.practiceRunTable,
  )..where((row) => row.runId.equals(runId))).getSingleOrNull();

  Future<PracticeRunTableData?> _neighbor(
    PracticeRunTableData current,
    PracticeRunFilter filter, {
    required bool newer,
  }) async {
    final query = database.select(database.practiceRunTable)
      ..where(
        (row) => _neighborWhere(
          row,
          current,
          filter,
          newer ? _NeighborDirection.newer : _NeighborDirection.earlier,
        ),
      )
      ..orderBy(
        _neighborOrder(
          currentUnknown: current.startedAtUtc == null,
          direction: newer
              ? _NeighborDirection.newer
              : _NeighborDirection.earlier,
        ),
      )
      ..limit(1);
    final rows = await query.get();
    return rows.isEmpty ? null : rows.single;
  }

  List<OrderingTerm Function(PracticeRunTable)> _neighborOrder({
    required bool currentUnknown,
    required _NeighborDirection direction,
  }) {
    if (direction == _NeighborDirection.newer) {
      return [
        (row) => OrderingTerm.asc(row.startedAtUtc),
        (row) => OrderingTerm.asc(row.runId),
      ];
    }
    if (currentUnknown) {
      return [(row) => OrderingTerm.desc(row.runId)];
    }
    return [
      (row) => OrderingTerm.asc(row.startedAtUtc.isNull()),
      (row) => OrderingTerm.desc(row.startedAtUtc),
      (row) => OrderingTerm.desc(row.runId),
    ];
  }
}

enum _NeighborDirection { earlier, newer }

Expression<bool> _neighborWhere(
  PracticeRunTable row,
  PracticeRunTableData current,
  PracticeRunFilter filter,
  _NeighborDirection direction,
) {
  final base = listeningReviewFilterExpression(row, filter);
  final started = current.startedAtUtc;
  final newer = direction == _NeighborDirection.newer;
  if (started == null) {
    if (newer) {
      return base & row.startedAtUtc.isNotNull();
    }
    return base &
        row.startedAtUtc.isNull() &
        row.runId.isSmallerThanValue(current.runId);
  }
  if (newer) {
    final condition =
        row.startedAtUtc.isBiggerThanValue(started) |
        (row.startedAtUtc.equals(started) &
            row.runId.isBiggerThanValue(current.runId));
    return base & row.startedAtUtc.isNotNull() & condition;
  }
  final lower =
      row.startedAtUtc.isSmallerThanValue(started) |
      (row.startedAtUtc.equals(started) &
          row.runId.isSmallerThanValue(current.runId));
  return base & (row.startedAtUtc.isNull() | lower);
}

TrainingRunReview? decodePracticeReview(String? json) =>
    decodeStoredReview(json);
