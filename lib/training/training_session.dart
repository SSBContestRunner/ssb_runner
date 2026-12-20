import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';

/// The contest, mode and difficulty a training session targets.
///
/// Sessions, armed replays, armed challenges and share payloads all refer to a
/// contest the same way, so the four fields travel together instead of
/// widening every constructor.
class TrainingSession {
  const new({
    required String contestId,
    required String contestName,
    required String modeId,
    required String difficultyId,
  }) : _data = (
         contestId: contestId,
         contestName: contestName,
         modeId: modeId,
         difficultyId: difficultyId,
         snapshot: null,
       );

  const new _(this._data);

  final ({
    String contestId,
    String contestName,
    String modeId,
    String difficultyId,
    DifficultySnapshot? snapshot,
  })
  _data;

  String get contestId => _data.contestId;
  String get contestName => _data.contestName;
  String get modeId => _data.modeId;

  /// Official preset id or `custom` for a custom configuration.
  String get difficultyId => _data.difficultyId;

  /// Full effective difficulty recorded with the session, or null for legacy
  /// records that only carry [difficultyId].
  DifficultySnapshot? get difficultySnapshot => _data.snapshot;

  /// Same session with [snapshot] attached.
  TrainingSession withSnapshot(DifficultySnapshot? snapshot) =>
      TrainingSession._((
        contestId: contestId,
        contestName: contestName,
        modeId: modeId,
        difficultyId: difficultyId,
        snapshot: snapshot,
      ));
}

/// The two independent seeds of one session (design §5.2).
///
/// The question seed determines the question sequence and the audio seed the
/// audio environment; they are kept apart so one can be re-rolled without
/// changing the other.
class TrainingSeeds {
  const new({required this.questionSeed, required this.audioSeed});

  final int questionSeed;
  final int audioSeed;
}

/// Identity of the question generator that produced a session's sequence.
///
/// Challenge links compare it before running so two builds never compare
/// sequences from different generators; legacy links without it are rejected
/// as incompatible instead of being silently re-generated.
class TrainingGeneration {
  const new({required this.generatorVersion, required this.profile});

  final int generatorVersion;

  /// `practice` for uniform practice/challenge sequences.
  final String profile;

  static const TrainingGeneration current = TrainingGeneration(
    generatorVersion: 1,
    profile: 'practice',
  );

  /// Sentinel for legacy share links that carried no generator identity.
  static const TrainingGeneration legacy = TrainingGeneration(
    generatorVersion: 0,
    profile: '',
  );

  bool get isCurrent =>
      generatorVersion == current.generatorVersion &&
      profile == current.profile;

  bool get isLegacy => generatorVersion == 0;

  Map<String, Object> toJson() => {
    'generatorVersion': generatorVersion,
    'profile': profile,
  };

  static TrainingGeneration? fromJson(Map<String, Object?> json) {
    final version = json['generatorVersion'];
    final profile = json['profile'];
    if (version is! int || version <= 0) return null;
    if (profile is! String || profile.isEmpty) return null;
    return TrainingGeneration(generatorVersion: version, profile: profile);
  }
}

/// The environment a whole session runs in: seeds, accent and duration.
///
/// Used by the share payload and by an armed challenge, which both know the
/// duration up front.
class TrainingSetup {
  const new({
    required this.seeds,
    required this.durationMinutes,
    this.accentId = 'auto',
    this.generation,
  });

  final TrainingSeeds seeds;
  final int durationMinutes;

  /// Incoming accent the session uses (`auto` follows the DXCC).
  final String accentId;

  /// Generator identity; null only for legacy share links and recordings.
  final TrainingGeneration? generation;
}

/// The environment a started run recorded: seeds, accent and locked duration.
///
/// The duration stays nullable because recordings made before it was stored
/// must keep decoding.
class TrainingRunEnvironment {
  const new({
    required this.seeds,
    this.accentId = 'auto',
    this.configuredDurationMinutes,
    this.generation,
  });

  final TrainingSeeds seeds;
  final String accentId;

  /// The duration locked when the run started, or null for legacy recordings.
  final int? configuredDurationMinutes;

  /// Generator identity recorded at run start, or null for legacy recordings.
  final TrainingGeneration? generation;
}

/// How a run was started: its id, wall-clock start and app version.
class TrainingRunStart {
  const new({
    required this.runId,
    required this.startedAt,
    this.appVersion = '',
  });

  final String runId;
  final DateTime startedAt;
  final String appVersion;
}
