import 'dart:async';

import 'package:drift/drift.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/listening_review/practice_run_legacy_builder.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Progress report of the background legacy-history import.
class ListeningReviewMigrationProgress {
  const new({required this.processed, required this.total, this.done = false});

  final int processed;
  final int total;
  final bool done;

  double get fraction => total <= 0 ? 1 : processed / total;
}

/// Imports pre-v8 history into the catalogue without blocking app startup.
///
/// Progress is recoverable through existing catalogue rows: every processed
/// run is upserted by `runId`, so an interrupted run resumes by skipping those
/// rows on the next start.
class ListeningReviewMigrationService {
  const new({required this.database, required this.settings});

  final AppDatabase database;
  final AppSettings settings;

  Future<void> run({
    void Function(ListeningReviewMigrationProgress progress)? onProgress,
  }) async {
    if (settings.listeningReviewMigrationCompleted) {
      onProgress?.call(
        const ListeningReviewMigrationProgress(
          processed: 0,
          total: 0,
          done: true,
        ),
      );
      return;
    }
    try {
      await _runImport(onProgress);
      settings.listeningReviewMigrationCompleted = true;
    } on Object catch (error, stackTrace) {
      log.error(
        'listening review migration failed; it will retry next start',
        tag: 'history.migration',
        error: CaughtError(error, stackTrace),
      );
      rethrow;
    }
  }

  Future<void> _runImport(
    void Function(ListeningReviewMigrationProgress progress)? onProgress,
  ) async {
    final existing = await _existingRunIds();
    final before = existing.length;
    final reviews = settings.sessionHistory;
    final runIds = await _distinctQsoRuns();
    final total = reviews.length + runIds.length;
    onProgress?.call(
      ListeningReviewMigrationProgress(processed: 0, total: total),
    );
    final reporter = _ProgressReporter(total: total, onProgress: onProgress);
    await _importReviews(reviews, existing, reporter);
    await _importQsoRuns(runIds, existing, reporter);
    log.info(
      'listening review migration finished',
      tag: 'history.migration',
      fields: {'created': existing.length - before},
    );
    reporter.finish();
  }

  Future<void> _importReviews(
    List<TrainingRunReview> reviews,
    Set<String> existing,
    _ProgressReporter reporter,
  ) async {
    final queued = <String>{};
    for (final review in reviews) {
      final runId = review.metadata.runId;
      if (_shouldImportReview(runId, existing, queued)) {
        await _importReview(review, existing);
      }
      await reporter.tick();
    }
  }

  bool _shouldImportReview(
    String runId,
    Set<String> existing,
    Set<String> queued,
  ) =>
      runId.trim().isNotEmpty && !existing.contains(runId) && queued.add(runId);

  Future<void> _importReview(
    TrainingRunReview review,
    Set<String> existing,
  ) async {
    final qsos = await _qsosForRun(review.metadata.runId);
    final entries = buildLegacyPracticeRuns(
      qsos: qsos,
      events: const <EventLogTableData>[],
      reviews: <TrainingRunReview>[review],
    );
    await _persist(entries, existing);
  }

  Future<void> _importQsoRuns(
    List<String> runIds,
    Set<String> existing,
    _ProgressReporter reporter,
  ) async {
    for (final runId in runIds) {
      if (runId.trim().isNotEmpty && !existing.contains(runId)) {
        await _importQsoRun(runId, existing);
      }
      await reporter.tick();
    }
  }

  Future<void> _importQsoRun(String runId, Set<String> existing) async {
    final qsos = await _qsosForRun(runId);
    final events = await _eventsForRun(runId);
    final entries = buildLegacyPracticeRuns(
      qsos: qsos,
      events: events,
      reviews: const <TrainingRunReview>[],
    );
    await _persist(entries, existing);
  }

  Future<void> _persist(
    List<PracticeRunEntry> entries,
    Set<String> existing,
  ) async {
    final store = PracticeRunWriteStore(database);
    for (final entry in entries) {
      if (existing.contains(entry.summary.runId)) continue;
      await store.upsertEntry(entry, entry.summary.counts);
      existing.add(entry.summary.runId);
    }
  }

  Future<Set<String>> _existingRunIds() async {
    final query = database.selectOnly(database.practiceRunTable)
      ..addColumns([database.practiceRunTable.runId]);
    final rows = await query.get();
    return {for (final row in rows) ?row.read(database.practiceRunTable.runId)};
  }

  Future<List<String>> _distinctQsoRuns() async {
    final table = database.qsoTable;
    final query = database.selectOnly(table)
      ..addColumns([table.runId])
      ..groupBy([table.runId]);
    final rows = await query.get();
    return [for (final row in rows) ?row.read(table.runId)];
  }

  Future<List<QsoTableData>> _qsosForRun(String runId) => (database.select(
    database.qsoTable,
  )..where((row) => row.runId.equals(runId))).get();

  Future<List<EventLogTableData>> _eventsForRun(String runId) =>
      (database.select(database.eventLogTable)
            ..where((row) => row.runId.equals(runId))
            ..orderBy([(row) => OrderingTerm.asc(row.id)]))
          .get();
}

class _ProgressReporter {
  new({required this.total, required this.onProgress});

  final int total;
  final void Function(ListeningReviewMigrationProgress progress)? onProgress;
  int processed = 0;

  Future<void> tick() async {
    processed++;
    onProgress?.call(
      ListeningReviewMigrationProgress(processed: processed, total: total),
    );
    await Future<void>.delayed(Duration.zero);
  }

  void finish() {
    onProgress?.call(
      ListeningReviewMigrationProgress(
        processed: total,
        total: total,
        done: true,
      ),
    );
  }
}

/// Marker used by restore to force the catalogue to be rebuilt from v1 data.
Future<void> backfillLegacyHistory(
  AppDatabase database, {
  required List<QsoTableData> qsos,
  required List<EventLogTableData> events,
  required List<TrainingRunReview> reviews,
}) async {
  final entries = buildLegacyPracticeRuns(
    qsos: qsos,
    events: events,
    reviews: reviews,
  );
  final store = PracticeRunWriteStore(database);
  for (final entry in entries) {
    await store.upsertEntry(entry, entry.summary.counts);
  }
}
