import 'package:drift/drift.dart';

/// One practice run in the listening-review catalogue.
///
/// The table is intentionally denormalised: list filtering, sorting and page
/// cursors read only display columns and never load event logs or QSO rows.
/// [reviewJson] keeps the complete `TrainingRunReview` snapshot when one was
/// recorded; recovered historical runs may have no reliable score or timing.
class PracticeRunTable extends Table {
  TextColumn get runId => text()();

  /// Start time in milliseconds since the Unix epoch (UTC), when known.
  IntColumn get startedAtUtc => integer().nullable()();

  /// True when [startedAtUtc] is derived from the run-start event write time
  /// rather than the run snapshot.
  BoolColumn get startedAtEstimated =>
      boolean().withDefault(const Constant(false))();

  IntColumn get endedAtUtc => integer().nullable()();

  TextColumn get contestId => text().nullable()();
  TextColumn get contestName => text().nullable()();
  TextColumn get modeId => text().nullable()();
  TextColumn get difficultyId => text().nullable()();

  /// Encoded `TrainingRunReview` snapshot, or null for a partial recovery.
  TextColumn get reviewJson => text().nullable()();

  /// `review` / `header` / `qso` — where the catalogue row came from.
  TextColumn get summarySource => text()();

  /// Effective QSO count (deduplicated, matching the review score line).
  IntColumn get effectiveQsoCount => integer().withDefault(const Constant(0))();

  /// Correct effective QSOs, matching the review score line.
  IntColumn get correctQsoCount => integer().withDefault(const Constant(0))();

  /// Every QSO row actually stored for the run, including duplicates.
  IntColumn get totalRecordCount => integer().withDefault(const Constant(0))();

  /// Actual QSO records with a callsign or exchange error.
  IntColumn get errorRecordCount => integer().withDefault(const Constant(0))();

  /// Actual QSO records currently marked for review.
  IntColumn get markedRecordCount => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {runId};
}
