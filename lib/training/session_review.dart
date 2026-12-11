import 'dart:convert';

import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';

/// Snapshot of the opponent's result in a same-seed challenge run.
///
/// Stored with the review (and carried by the share payload) so a later replay
/// or share still shows the VS comparison. Absent on ordinary runs.
class ChallengeTarget {
  const new({
    required this.score,
    required this.qsoCount,
    required this.correctCount,
    required this.effectiveDurationSeconds,
    this.challengerCallsign,
    this.sourceAppVersion,
  });

  factory fromJson(Map<String, dynamic> json) => ChallengeTarget(
    challengerCallsign: _optionalText(json['cs']),
    score: json['sc'] as int? ?? 0,
    qsoCount: json['q'] as int? ?? 0,
    correctCount: json['ok'] as int? ?? 0,
    effectiveDurationSeconds: json['es'] as int? ?? 0,
    sourceAppVersion: _optionalText(json['av']),
  );

  final String? challengerCallsign;
  final int score;
  final int qsoCount;
  final int correctCount;
  final int effectiveDurationSeconds;
  final String? sourceAppVersion;

  double get accuracy => qsoCount <= 0 ? 0 : correctCount / qsoCount;

  double get qsosPerHour => effectiveDurationSeconds <= 0
      ? 0
      : qsoCount * 3600 / effectiveDurationSeconds;

  Map<String, Object> toJson() => {
    if (challengerCallsign != null && challengerCallsign!.isNotEmpty)
      'cs': challengerCallsign!,
    'sc': score,
    'q': qsoCount,
    'ok': correctCount,
    'es': effectiveDurationSeconds,
    if (sourceAppVersion != null && sourceAppVersion!.isNotEmpty)
      'av': sourceAppVersion!,
  };

  static String? _optionalText(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

class TrainingRunMetadata {
  const new({
    required this.runId,
    required this.contestId,
    required this.contestName,
    required this.modeId,
    required this.difficultyId,
    required this.questionSeed,
    required this.audioSeed,
    required this.startedAt,
    this.appVersion = '',
    this.accentId = 'auto',
    this.configuredDurationMinutes,
    this.challengeTarget,
  });

  final String runId;
  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;

  /// Determines the question sequence (callsign, exchange, pile-up, phonic).
  final int questionSeed;

  /// Determines the audio environment (noise bed, SNR noise, QSB phase).
  final int audioSeed;
  final String appVersion;
  final DateTime startedAt;

  /// Incoming accent used by the run (`auto` when it followed the DXCC).
  final String accentId;

  /// The duration locked when the run started, or null for legacy recordings.
  final int? configuredDurationMinutes;

  /// Opponent snapshot when this run answered a same-seed challenge.
  final ChallengeTarget? challengeTarget;
}

/// One recorded answer in a run. The replay engine replays these recorded
/// answers rather than recomputing them, so history stays replayable even if
/// the generation algorithm changes later (design §5.5).
class TrainingRunEvent {
  const new({
    required this.elapsedMs,
    required this.type,
    required this.callsign,
    required this.exchange,
    this.pileupCallsigns = const [],
    this.pileupExchanges = const {},
    this.modeId = '',
  });
  factory fromJson(Map<String, dynamic> json) => TrainingRunEvent(
    elapsedMs: json['elapsedMs'] as int? ?? 0,
    type: json['type'] as String? ?? 'answer',
    callsign: json['callsign'] as String? ?? '',
    exchange: json['exchange'] as String? ?? '',
    pileupCallsigns:
        (json['pileupCallsigns'] as List<dynamic>?)
            ?.map((item) => item as String)
            .toList() ??
        const [],
    pileupExchanges:
        (json['pileupExchanges'] as Map<String, dynamic>?)?.map(
          (key, value) => MapEntry(key, value as String),
        ) ??
        const {},
    modeId: json['modeId'] as String? ?? '',
  );

  final int elapsedMs;

  /// answer / submit / nocopy / worked-before
  final String type;
  final String callsign;
  final String exchange;
  final List<String> pileupCallsigns;
  final Map<String, String> pileupExchanges;
  final String modeId;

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

class TrainingRunLog {
  const new({
    required this.metadata,
    required this.events,
    required this.review,
  });

  final TrainingRunMetadata metadata;
  final List<TrainingRunEvent> events;
  final TrainingRunReview review;
}

class TrainingRunReview {
  const new({
    required this.metadata,
    required this.endedAt,
    required this.qsoCount,
    required this.correctCount,
    required this.callsignErrors,
    required this.exchangeErrors,
    required this.score,
    this.duplicateCount = 0,
    this.endReason = 'stopped',
    this.pauseCount = 0,
    this.pausedDuration = Duration.zero,
  });
  factory fromQsos({
    required TrainingRunMetadata metadata,
    required List<QsoTableData> qsos,
    required int score,
    String endReason = 'stopped',
    int pauseCount = 0,
    Duration pausedDuration = Duration.zero,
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
      endedAt: DateTime.now().toUtc(),
      qsoCount: unique.length,
      correctCount: correct,
      callsignErrors: unique
          .where((qso) => qso.callsign != qso.callsignCorrect)
          .length,
      exchangeErrors: unique
          .where((qso) => qso.exchange != qso.exchangeCorrect)
          .length,
      score: score,
      duplicateCount: originalCount - unique.length,
      endReason: endReason,
      pauseCount: pauseCount,
      pausedDuration: pausedDuration,
    );
  }

  factory decode(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    // Backward compatibility: pre-seed versions stored a single `seed`.
    final legacySeed = json['seed'] as int? ?? 0;
    final questionSeed = json['questionSeed'] as int? ?? legacySeed;
    final audioSeed = json['audioSeed'] as int? ?? legacySeed;
    return TrainingRunReview(
      metadata: TrainingRunMetadata(
        runId: json['runId'] as String,
        contestId: json['contestId'] as String,
        contestName: json['contestName'] as String,
        modeId: json['modeId'] as String,
        difficultyId: json['difficultyId'] as String,
        questionSeed: questionSeed,
        audioSeed: audioSeed,
        appVersion: json['appVersion'] as String? ?? '',
        accentId: json['accentId'] as String? ?? 'auto',
        configuredDurationMinutes: json['configuredDurationMinutes'] as int?,
        challengeTarget: json['challengeTarget'] is Map<String, dynamic>
            ? ChallengeTarget.fromJson(
                json['challengeTarget'] as Map<String, dynamic>,
              )
            : null,
        startedAt: DateTime.parse(json['startedAt'] as String),
      ),
      endedAt: DateTime.parse(json['endedAt'] as String),
      qsoCount: json['qsoCount'] as int,
      correctCount: json['correctCount'] as int,
      callsignErrors: json['callsignErrors'] as int,
      exchangeErrors: json['exchangeErrors'] as int,
      score: json['score'] as int,
      duplicateCount: json['duplicateCount'] as int? ?? 0,
      endReason: json['endReason'] as String? ?? 'stopped',
      pauseCount: json['pauseCount'] as int? ?? 0,
      pausedDuration: Duration(
        milliseconds: json['pausedDurationMs'] as int? ?? 0,
      ),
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
