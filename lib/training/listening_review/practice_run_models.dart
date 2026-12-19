/// How a catalogue row was obtained.
enum PracticeRunSource {
  review('review'),
  header('header'),
  qso('qso');

  new(this.id);

  final String id;

  static PracticeRunSource fromId(String? id) =>
      PracticeRunSource.values.firstWhere(
        (source) => source.id == id,
        orElse: () => PracticeRunSource.qso,
      );
}

/// The contest fields a run remembers. Partial historical runs may be unknown.
class PracticeRunContest {
  const new({this.contestId, this.contestName});

  final String? contestId;
  final String? contestName;

  String get displayName => (contestName == null || contestName!.trim().isEmpty)
      ? (contestId ?? '')
      : contestName!;
}

class PracticeRunSetup {
  const new({
    required this.contest,
    this.modeId,
    this.difficultyId,
    this.source = PracticeRunSource.qso,
  });

  final PracticeRunContest contest;
  final String? modeId;
  final String? difficultyId;
  final PracticeRunSource source;
}

class PracticeRunSchedule {
  const new({
    this.startedAtUtc,
    this.startedAtEstimated = false,
    this.endedAtUtc,
  });

  final DateTime? startedAtUtc;
  final bool startedAtEstimated;
  final DateTime? endedAtUtc;
}

/// Effective score-line counts plus actual-record review counts.
class QsoScoreCounts {
  const new({this.effective = 0, this.correct = 0});

  final int effective;
  final int correct;

  double get accuracy => effective == 0 ? 0 : correct / effective;
}

class QsoRecordCounts {
  const new({this.total = 0, this.errors = 0, this.marked = 0});

  final int total;
  final int errors;
  final int marked;

  int get reviewQueue => errors + marked; // Union is computed per record.
}

class PracticeRunCounts {
  const new({
    this.score = const QsoScoreCounts(),
    this.records = const QsoRecordCounts(),
  });

  final QsoScoreCounts score;
  final QsoRecordCounts records;

  int get effectiveQsoCount => score.effective;
  int get correctQsoCount => score.correct;
  double get accuracy => score.accuracy;
  int get totalRecordCount => records.total;
  int get errorRecordCount => records.errors;
  int get markedRecordCount => records.marked;
  bool get hasDetails => records.total > 0;
  int get duplicateRecordCount =>
      records.total > effectiveQsoCount ? records.total - effectiveQsoCount : 0;
}

/// One run in the listening-review catalogue.
class PracticeRunSummary {
  const new({
    required this.runId,
    required this.schedule,
    required this.setup,
    required this.counts,
  });

  final String runId;
  final PracticeRunSchedule schedule;
  final PracticeRunSetup setup;
  final PracticeRunCounts counts;

  String get contestName => setup.contest.displayName;

  PracticeRunSummary copyWithCounts(PracticeRunCounts next) =>
      PracticeRunSummary(
        runId: runId,
        schedule: schedule,
        setup: setup,
        counts: next,
      );
}

/// Catalogue metadata plus the optional full review snapshot.
class PracticeRunEntry {
  const new({required this.summary, this.reviewJson});

  final PracticeRunSummary summary;
  final String? reviewJson;

  bool get hasReviewSnapshot => reviewJson != null && reviewJson!.isNotEmpty;
}
