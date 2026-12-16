import 'dart:async';

import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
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
    String endReason,
  ) async {
    final qsos =
        await (database.qsoTable.select()
              ..where((row) => row.runId.equals(run.runId)))
            .get();
    final review = TrainingRunReview.fromQsos(
      metadata: run,
      qsos: qsos,
      score: contestType.scoreCalculator.calculateScore(qsos).score,
      timing: TrainingRunTiming(
        endedAt: DateTime.now().toUtc(),
        endReason: endReason,
        pauseCount: timer.pauseCount,
        pausedDuration: timer.pausedDuration,
      ),
    );
    final firstSession = settings.sessionHistory.isEmpty;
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
}
