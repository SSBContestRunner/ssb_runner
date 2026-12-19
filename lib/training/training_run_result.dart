/// The score line of a finished run.
class TrainingRunScore {
  const new({
    required this.score,
    required this.qsoCount,
    required this.correctCount,
  });

  final int score;
  final int qsoCount;
  final int correctCount;
}

/// The copy errors of a finished run.
class TrainingRunErrors {
  const new({required this.callsignErrors, required this.exchangeErrors});

  final int callsignErrors;
  final int exchangeErrors;
}

/// The complete tally of a finished run: score line, errors and records.
class TrainingRunTally {
  const new({
    required this.score,
    required this.errors,
    this.duplicateCount = 0,
    this.markedCount = 0,
  });

  final TrainingRunScore score;
  final TrainingRunErrors errors;

  /// QSOs worked more than once; they are excluded from [score].
  final int duplicateCount;

  /// Stored QSO rows the operator marked for later review.
  final int markedCount;
}

/// When and how a run ended, including the time it spent paused.
class TrainingRunTiming {
  const new({
    required this.endedAt,
    this.endReason = 'stopped',
    this.pauseCount = 0,
    this.pausedDuration = Duration.zero,
  });

  final DateTime endedAt;
  final String endReason;

  /// How many times the run was paused, and how long it stayed paused.
  final int pauseCount;
  final Duration pausedDuration;
}

/// One recorded answer in a run. The replay engine replays these recorded
/// answers rather than recomputing them, so history stays replayable even if
/// the generation algorithm changes later (design §5.5).
class TrainingRecordedAnswer {
  const new({
    required this.callsign,
    required this.exchange,
    this.pileupCallsigns = const [],
    this.pileupExchanges = const {},
  });

  final String callsign;
  final String exchange;
  final List<String> pileupCallsigns;
  final Map<String, String> pileupExchanges;
}
