part of 'session_review.dart';

/// One recorded answer in a run, plus the round markers around it.
///
/// The replay engine replays the recorded answers instead of recomputing them,
/// so history stays replayable even if the generation algorithm changes later
/// (design §5.5).
class TrainingRunEvent {
  const new({
    required this.elapsedMs,
    required this.type,
    required this.answer,
    this.modeId = '',
  });

  factory fromJson(Map<String, Object?> json) => TrainingRunEvent(
    elapsedMs: _jsonInt(json['elapsedMs']),
    type: _jsonTextOr(json['type'], 'answer'),
    answer: TrainingRecordedAnswer(
      callsign: _jsonTextOr(json['callsign'], ''),
      exchange: _jsonTextOr(json['exchange'], ''),
      pileupCallsigns: _jsonStringList(json['pileupCallsigns']),
      pileupExchanges: _jsonStringMap(json['pileupExchanges']),
    ),
    modeId: _jsonTextOr(json['modeId'], ''),
  );

  final int elapsedMs;

  /// answer / submit / nocopy / worked-before
  final String type;

  /// The served answer this event records.
  final TrainingRecordedAnswer answer;

  final String modeId;

  String get callsign => answer.callsign;
  String get exchange => answer.exchange;
  List<String> get pileupCallsigns => answer.pileupCallsigns;
  Map<String, String> get pileupExchanges => answer.pileupExchanges;

  Map<String, Object> toJson() => {
    'elapsedMs': elapsedMs,
    'type': type,
    'callsign': callsign,
    'exchange': exchange,
    'pileupCallsigns': pileupCallsigns,
    if (pileupExchanges.isNotEmpty) 'pileupExchanges': pileupExchanges,
    'modeId': modeId,
  };
}

/// The score summary of a finished run.
class TrainingRunReview {
  /// The grouped arguments are unpacked into the flat fields below, which are
  /// the read API of a review; four parameters are all the strict gates allow
  /// (docs/design/quality_gates_strict.md §3).
  new({
    required this.metadata,
    required TrainingRunTally tally,
    required TrainingRunTiming timing,
  }) : score = tally.score.score,
       qsoCount = tally.score.qsoCount,
       correctCount = tally.score.correctCount,
       callsignErrors = tally.errors.callsignErrors,
       exchangeErrors = tally.errors.exchangeErrors,
       duplicateCount = tally.duplicateCount,
       endedAt = timing.endedAt,
       endReason = timing.endReason,
       pauseCount = timing.pauseCount,
       pausedDuration = timing.pausedDuration;

  /// Builds a review from the worked QSOs.
  ///
  /// [timing] carries when and how the run ended, so the review never reads the
  /// wall clock itself and the caller owns the end timestamp.
  factory fromQsos({
    required TrainingRunMetadata metadata,
    required List<QsoTableData> qsos,
    required int score,
    required TrainingRunTiming timing,
  }) {
    final originalCount = qsos.length;
    final unique = uniqueQsos(qsos);
    final correct = unique
        .where(
          (qso) =>
              qso.callsign == qso.callsignCorrect &&
              qso.exchange == qso.exchangeCorrect,
        )
        .length;
    return TrainingRunReview(
      metadata: metadata,
      tally: TrainingRunTally(
        score: TrainingRunScore(
          score: score,
          qsoCount: unique.length,
          correctCount: correct,
        ),
        errors: TrainingRunErrors(
          callsignErrors: unique
              .where((qso) => qso.callsign != qso.callsignCorrect)
              .length,
          exchangeErrors: unique
              .where((qso) => qso.exchange != qso.exchangeCorrect)
              .length,
        ),
        duplicateCount: originalCount - unique.length,
      ),
      timing: timing,
    );
  }

  /// Decodes a review written by [encode], including legacy seed layouts.
  factory decode(String source) {
    final json = _jsonObject(jsonDecode(source));
    // Backward compatibility: pre-seed versions stored a single `seed`.
    final legacySeed = _jsonInt(json['seed']);
    return TrainingRunReview(
      metadata: _metadataFromJson(json, legacySeed),
      tally: _tallyFromJson(json),
      timing: _timingFromJson(json),
    );
  }

  final TrainingRunMetadata metadata;
  final DateTime endedAt;
  final int qsoCount;
  final int correctCount;
  final int callsignErrors;
  final int exchangeErrors;
  final int score;
  final int duplicateCount;
  final String endReason;

  /// How many times the run was paused, and how long it stayed paused.
  final int pauseCount;

  final Duration pausedDuration;

  double get accuracy => qsoCount == 0 ? 0 : correctCount / qsoCount;

  /// Effective practice time: wall-clock span minus paused time. QSO rate uses
  /// this, so a long pause cannot inflate the score per hour.
  Duration get duration {
    final wall = endedAt.difference(metadata.startedAt);
    final effective = wall - pausedDuration;
    return effective.isNegative ? Duration.zero : effective;
  }

  double get qsosPerHour =>
      duration.inSeconds == 0 ? 0 : qsoCount * 3600 / duration.inSeconds;

  Map<String, Object> toJson() => {
    'runId': metadata.runId,
    'contestId': metadata.contestId,
    'contestName': metadata.contestName,
    'modeId': metadata.modeId,
    'difficultyId': metadata.difficultyId,
    'questionSeed': metadata.questionSeed,
    'audioSeed': metadata.audioSeed,
    'appVersion': metadata.appVersion,
    'accentId': metadata.accentId,
    if (metadata.configuredDurationMinutes != null)
      'configuredDurationMinutes': metadata.configuredDurationMinutes!,
    if (metadata.challengeTarget != null)
      'challengeTarget': metadata.challengeTarget!.toJson(),
    'startedAt': metadata.startedAt.toIso8601String(),
    'endedAt': endedAt.toIso8601String(),
    'qsoCount': qsoCount,
    'correctCount': correctCount,
    'callsignErrors': callsignErrors,
    'exchangeErrors': exchangeErrors,
    'score': score,
    'duplicateCount': duplicateCount,
    'endReason': endReason,
    'pauseCount': pauseCount,
    'pausedDurationMs': pausedDuration.inMilliseconds,
  };

  String encode() => jsonEncode(toJson());
}
