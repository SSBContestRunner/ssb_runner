import 'dart:async';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/db/practice_run_settlement_store.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';

/// Builds the review of a finished run, saves it and announces it.
///
/// The review stream is what callers and tests treat as "run fully saved", so
/// the announcement is the last thing this writer does.
class ContestRunReviewWriter {
  const new({
    required this.database,
    required this.settings,
    required this.timer,
    required this.reviews,
  });

  final AppDatabase database;
  final AppSettings settings;
  final ContestTimer timer;
  final StreamController<TrainingRunReview> reviews;

  /// Scores the run that just left the field and publishes its review.
  Future<bool> finish(
    TrainingRunMetadata run,
    ContestType contestType,
    String endReason, {
    DateTime? endedAt,
  }) async {
    final freezeEnd = endedAt ?? DateTime.now().toUtc();
    final timing = TrainingRunTiming(
      endedAt: freezeEnd,
      endReason: endReason,
      pauseCount: timer.pauseCount,
      pausedDuration: timer.pausedDuration,
    );
    final store = PracticeRunSettlementStore(database);
    final firstSession = await store.countCompleted() == 0;
    final review = await database.transaction(() async {
      final qsos = await _qsosForRun(run.runId);
      final calculated = TrainingRunReview.fromQsos(
        metadata: run,
        qsos: qsos,
        score: contestType.scoreCalculator.calculateScore(qsos).score,
        timing: timing,
      );
      await store.saveCompletedRun(
        run: run,
        review: calculated,
        qsos: qsos,
        endedAt: freezeEnd,
      );
      return calculated;
    });
    if (!await settings.saveSessionReview(review)) {
      return false;
    }
    if (firstSession) {
      // The first saved session is the best moment to suggest a backup: there
      // is something to lose, and the list is still small.
      backupReminderRevision.value++;
    }
    reviews.add(review);
    return true;
  }

  Future<List<QsoTableData>> _qsosForRun(String runId) =>
      (database.select(database.qsoTable)
            ..where((row) => row.runId.equals(runId))
            ..orderBy([(row) => OrderingTerm.asc(row.id)]))
          .get();
}
