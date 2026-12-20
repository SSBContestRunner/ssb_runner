import 'dart:convert';

import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/ranked_run_summary.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

part 'session_review_json.dart';
part 'session_review_run.dart';

/// Snapshot of the opponent's result in a same-seed challenge run.
///
/// Stored with the review (and carried by the share payload) so a later replay
/// or share still shows the VS comparison. Absent on ordinary runs.
class ChallengeTarget {
  const new({
    required this.result,
    required this.effectiveDurationSeconds,
    this.challengerCallsign,
    this.sourceAppVersion,
  });

  factory fromJson(Map<String, Object?> json) => ChallengeTarget(
    result: TrainingRunScore(
      score: _jsonInt(json['sc']),
      qsoCount: _jsonInt(json['q']),
      correctCount: _jsonInt(json['ok']),
    ),
    effectiveDurationSeconds: _jsonInt(json['es']),
    challengerCallsign: _optionalText(json['cs']),
    sourceAppVersion: _optionalText(json['av']),
  );

  /// The opponent's score line.
  ///
  /// The grouped fields exist because the strict gates cap every constructor at
  /// four parameters (docs/design/quality_gates_strict.md §3); [score],
  /// [qsoCount] and [correctCount] are the read API.
  final TrainingRunScore result;

  /// The opponent's effective practice time, in seconds.
  final int effectiveDurationSeconds;

  final String? challengerCallsign;
  final String? sourceAppVersion;

  int get score => result.score;
  int get qsoCount => result.qsoCount;
  int get correctCount => result.correctCount;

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
}

/// Everything a review records about how its run was set up.
class TrainingRunMetadata {
  new({
    required TrainingSession session,
    required TrainingRunEnvironment environment,
    required TrainingRunStart start,
    this.challengeTarget,
  }) : runId = start.runId,
       contestId = session.contestId,
       contestName = session.contestName,
       modeId = session.modeId,
       difficultyId = session.difficultyId,
       difficultySnapshot = session.difficultySnapshot,
       questionSeed = environment.seeds.questionSeed,
       audioSeed = environment.seeds.audioSeed,
       startedAt = start.startedAt,
       appVersion = start.appVersion,
       accentId = environment.accentId,
       configuredDurationMinutes = environment.configuredDurationMinutes,
       generation = environment.generation;

  final String runId;
  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;

  /// Full effective difficulty recorded with the run, or null for legacy runs.
  final DifficultySnapshot? difficultySnapshot;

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

  /// Generator identity recorded with the run, or null for legacy recordings.
  final TrainingGeneration? generation;

  /// Opponent snapshot when this run answered a same-seed challenge.
  final ChallengeTarget? challengeTarget;

  int? get generatorVersion => generation?.generatorVersion;
  String? get generationProfile => generation?.profile;

  /// Same metadata with [snapshot] attached when none was recorded.
  TrainingRunMetadata withDifficultySnapshot(DifficultySnapshot snapshot) =>
      TrainingRunMetadata(
        session: TrainingSession(
          contestId: contestId,
          contestName: contestName,
          modeId: modeId,
          difficultyId: difficultyId,
        ).withSnapshot(difficultySnapshot ?? snapshot),
        environment: TrainingRunEnvironment(
          seeds: TrainingSeeds(
            questionSeed: questionSeed,
            audioSeed: audioSeed,
          ),
          accentId: accentId,
          configuredDurationMinutes: configuredDurationMinutes,
          generation: generation,
        ),
        start: TrainingRunStart(
          runId: runId,
          startedAt: startedAt,
          appVersion: appVersion,
        ),
        challengeTarget: challengeTarget,
      );
}
