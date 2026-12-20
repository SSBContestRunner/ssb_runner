import 'package:drift/drift.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/listening_review_queries.dart';
import 'package:ssb_runner/db/table/practice_run_table.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';

/// Result of one keyset-paginated catalogue query.
class PracticeRunPage {
  const new({required this.items, required this.hasMore, this.cursor});

  final List<PracticeRunSummary> items;
  final bool hasMore;
  final PracticeRunCursor? cursor;
}

/// Read-only catalogue queries used by the history list and filters.
class PracticeRunListStore {
  const new(this.database);

  final AppDatabase database;

  Future<PracticeRunPage> queryPage(
    PracticeRunFilter filter, {
    PracticeRunCursor? cursor,
    int limit = 50,
  }) async {
    final query = database.select(database.practiceRunTable)
      ..where((row) {
        var expression = listeningReviewFilterExpression(row, filter);
        if (cursor != null) {
          expression = expression & _cursorExpression(row, cursor);
        }
        return expression;
      })
      ..orderBy([
        (row) => OrderingTerm.asc(row.startedAtUtc.isNull()),
        (row) => OrderingTerm.desc(row.startedAtUtc),
        (row) => OrderingTerm.desc(row.runId),
      ])
      ..limit(limit + 1);
    final rows = await query.get();
    final hasMore = rows.length > limit;
    final pageRows = hasMore ? rows.take(limit).toList() : rows;
    final items = [
      for (final row in pageRows) listeningReviewSummaryFromRow(row),
    ];
    final last = items.isEmpty
        ? null
        : PracticeRunCursor(
            startedAtUtc:
                items.last.schedule.startedAtUtc?.millisecondsSinceEpoch,
            runId: items.last.runId,
          );
    return PracticeRunPage(items: items, hasMore: hasMore, cursor: last);
  }

  Future<int> countAll() async {
    final count = database.practiceRunTable.runId.count();
    final query = database.selectOnly(database.practiceRunTable)
      ..addColumns([count]);
    final row = await query.getSingle();
    return row.read<int>(count) ?? 0;
  }

  Future<int> countMatching(PracticeRunFilter filter) async {
    final count = database.practiceRunTable.runId.count();
    final query = database.selectOnly(database.practiceRunTable)
      ..addColumns([count])
      ..where(
        listeningReviewFilterExpression(database.practiceRunTable, filter),
      );
    final row = await query.getSingle();
    return row.read<int>(count) ?? 0;
  }

  /// Distinct local calendar months among catalogue rows with a known start.
  Future<List<PracticeRunMonth>> availableMonths() async {
    final query = database.selectOnly(database.practiceRunTable)
      ..addColumns([database.practiceRunTable.startedAtUtc])
      ..where(database.practiceRunTable.startedAtUtc.isNotNull());
    final rows = await query.get();
    final months = <PracticeRunMonth>{};
    for (final row in rows) {
      final ms = row.read(database.practiceRunTable.startedAtUtc);
      if (ms == null) continue;
      final local = DateTime.fromMillisecondsSinceEpoch(
        ms,
        isUtc: true,
      ).toLocal();
      months.add(PracticeRunMonth(local.year, local.month));
    }
    final result = months.toList()
      ..sort(
        (a, b) => b.year != a.year
            ? b.year.compareTo(a.year)
            : b.month.compareTo(a.month),
      );
    return result;
  }
}

Expression<bool> _cursorExpression(
  PracticeRunTable row,
  PracticeRunCursor cursor,
) {
  final started = cursor.startedAtUtc;
  if (started == null) {
    return row.startedAtUtc.isNull() &
        row.runId.isSmallerThanValue(cursor.runId);
  }
  final sameStartAndOlder =
      row.startedAtUtc.equals(started) &
      row.runId.isSmallerThanValue(cursor.runId);
  return row.startedAtUtc.isNull() |
      row.startedAtUtc.isSmallerThanValue(started) |
      sameStartAndOlder;
}
