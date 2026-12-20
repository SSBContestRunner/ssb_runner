import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/training_session.dart';

/// The self-describing header written as the first event of every new run.
/// It only proves ownership of the recording; it never overrides a pending
/// replay (design §7.7).
class RecordedRunHeader {
  const new({
    required this.session,
    required this.environment,
    this.appVersion = '',
    this.replayOfRunId,
  });
  factory fromJson(Map<String, Object?> json) => RecordedRunHeader(
    session: TrainingSession(
      contestId: _stringOrUnknown(json['contestId']),
      contestName: _stringOrUnknown(json['contestName']),
      modeId: _stringOrUnknown(json['modeId']),
      difficultyId: _stringOrUnknown(json['difficultyId']),
    ).withSnapshot(DifficultySnapshot.fromJson(json['difficultySnapshot'])),
    environment: TrainingRunEnvironment(
      seeds: TrainingSeeds(
        questionSeed: json['questionSeed'] as int? ?? 0,
        audioSeed: json['audioSeed'] as int? ?? 0,
      ),
      accentId: json['accentId'] as String? ?? 'auto',
      generation: _generationOrNull(json),
    ),
    appVersion: json['appVersion'] as String? ?? '',
    replayOfRunId: json['replayOfRunId'] as String?,
  );

  /// Contest, mode and difficulty recorded with the run.
  final TrainingSession session;

  /// Seeds and accent recorded with the run.
  final TrainingRunEnvironment environment;
  final String appVersion;
  final String? replayOfRunId;

  String get contestId => session.contestId;
  String get contestName => session.contestName;
  String get modeId => session.modeId;
  String get difficultyId => session.difficultyId;
  int get questionSeed => environment.seeds.questionSeed;
  int get audioSeed => environment.seeds.audioSeed;
  String get accentId => environment.accentId;

  Map<String, Object?> toJson() => {
    'contestId': contestId,
    'contestName': contestName,
    'modeId': modeId,
    'difficultyId': difficultyId,
    if (session.difficultySnapshot case final snapshot?)
      'difficultySnapshot': snapshot.toJson(),
    'questionSeed': questionSeed,
    'audioSeed': audioSeed,
    'accentId': accentId,
    if (environment.generation case final generation?) ...generation.toJson(),
    'appVersion': appVersion,
    'replayOfRunId': replayOfRunId,
  };

  static String _stringOrUnknown(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    return unknownReplayField;
  }

  static TrainingGeneration? _generationOrNull(Map<String, Object?> json) {
    final version = json['generatorVersion'];
    final profile = json['profile'];
    if (version is int &&
        version > 0 &&
        profile is String &&
        profile.isNotEmpty) {
      return TrainingGeneration(generatorVersion: version, profile: profile);
    }
    return null;
  }
}
