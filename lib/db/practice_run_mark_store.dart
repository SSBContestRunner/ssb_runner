import 'package:drift/drift.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';

/// Mark writes scoped to one run/QSO, serialised by the caller per row.
class PracticeRunMarkStore {
  const new(this.database);

  final AppDatabase database;

  static Future<void> _pending = Future<void>.value();

  /// Waits until every mark write accepted so far has finished.
  static Future<void> waitForPendingWrites() => _pending;

  /// Writes [marked] to the exact QSO row and refreshes catalogue counts in
  /// the same transaction. Returns false when the row no longer exists.
  Future<bool> setMarked({
    required String runId,
    required int qsoId,
    required bool marked,
  }) {
    final result = _pending.then(
      (_) => _write(runId: runId, qsoId: qsoId, marked: marked),
    );
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> _write({
    required String runId,
    required int qsoId,
    required bool marked,
  }) async {
    return await database.transaction(() async {
      final updated =
          await (database.update(
                database.qsoTable,
              )..where((row) => row.runId.equals(runId) & row.id.equals(qsoId)))
              .write(QsoTableCompanion(isMarked: Value(marked)));
      if (updated == 0) return false;
      await PracticeRunWriteStore(database).refreshCounts(runId);
      return true;
    });
  }
}
