import 'dart:convert';

import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_session.dart';

/// Marker stored when a persisted replay field is missing or unreadable. The
/// value is never guessed: a replay armed with unknown fields is aborted at
/// run start instead of silently falling back to another contest.
const String unknownReplayField = 'unknown';

/// The next session's replay intent (design §7.1).
///
/// It describes what to replay, not what the operator currently configured,
/// so arming it never changes the ordinary contest/mode/difficulty settings.
class PendingReplay {
  new({
    required this.runId,
    required TrainingSession session,
    required TrainingSeeds seeds,
    required this.armedAtUtc,
  }) : contestId = session.contestId,
       contestName = session.contestName,
       modeId = session.modeId,
       difficultyId = session.difficultyId,
       difficultySnapshot = session.difficultySnapshot,
       questionSeed = seeds.questionSeed,
       audioSeed = seeds.audioSeed;

  factory fromReview(TrainingRunReview review, {DateTime? armedAtUtc}) =>
      PendingReplay(
        runId: review.metadata.runId,
        session: TrainingSession(
          contestId: review.metadata.contestId,
          contestName: review.metadata.contestName,
          modeId: review.metadata.modeId,
          difficultyId: review.metadata.difficultyId,
        ).withSnapshot(review.metadata.difficultySnapshot),
        seeds: TrainingSeeds(
          questionSeed: review.metadata.questionSeed,
          audioSeed: review.metadata.audioSeed,
        ),
        armedAtUtc: armedAtUtc ?? DateTime.now().toUtc(),
      );

  factory fromJson(Map<String, Object?> json) => PendingReplay(
    runId: _stringOrUnknown(json['runId']),
    session: TrainingSession(
      contestId: _stringOrUnknown(json['contestId']),
      contestName: _stringOrUnknown(json['contestName']),
      modeId: _stringOrUnknown(json['modeId']),
      difficultyId: _stringOrUnknown(json['difficultyId']),
    ).withSnapshot(DifficultySnapshot.fromJson(json['difficultySnapshot'])),
    seeds: TrainingSeeds(
      questionSeed: _intOrZero(json['questionSeed']),
      audioSeed: _intOrZero(json['audioSeed']),
    ),
    armedAtUtc: _parseDate(json['armedAtUtc']),
  );

  final String runId;
  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;

  /// Effective difficulty recorded for the replayed session, when present.
  final DifficultySnapshot? difficultySnapshot;
  final int questionSeed;
  final int audioSeed;
  final DateTime armedAtUtc;

  bool get hasKnownContest => contestId != unknownReplayField;
  bool get hasKnownMode => modeId != unknownReplayField;
  bool get hasKnownDifficulty => difficultyId != unknownReplayField;

  Map<String, Object> toJson() => {
    'runId': runId,
    'contestId': contestId,
    'contestName': contestName,
    'modeId': modeId,
    'difficultyId': difficultyId,
    if (difficultySnapshot case final snapshot?)
      'difficultySnapshot': snapshot.toJson(),
    'questionSeed': questionSeed,
    'audioSeed': audioSeed,
    'armedAtUtc': armedAtUtc.toIso8601String(),
  };

  String encode() => jsonEncode(toJson());

  static String _stringOrUnknown(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    return unknownReplayField;
  }

  static int _intOrZero(Object? value) => value == null ? 0 : value as int;

  static DateTime _parseDate(Object? value) {
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
}
