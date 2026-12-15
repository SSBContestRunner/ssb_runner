/// The contest, mode and difficulty a training session targets.
///
/// Sessions, armed replays, armed challenges and share payloads all refer to a
/// contest the same way, so the four fields travel together instead of
/// widening every constructor.
class TrainingSession {
  const new({
    required this.contestId,
    required this.contestName,
    required this.modeId,
    required this.difficultyId,
  });

  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;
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

/// The environment a whole session runs in: seeds, accent and duration.
///
/// Used by the share payload and by an armed challenge, which both know the
/// duration up front.
class TrainingSetup {
  const new({
    required this.seeds,
    required this.durationMinutes,
    this.accentId = 'auto',
  });

  final TrainingSeeds seeds;
  final int durationMinutes;

  /// Incoming accent the session uses (`auto` follows the DXCC).
  final String accentId;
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
  });

  final TrainingSeeds seeds;
  final String accentId;

  /// The duration locked when the run started, or null for legacy recordings.
  final int? configuredDurationMinutes;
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
