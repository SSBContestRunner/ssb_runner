import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_session.dart';

export 'package:ssb_runner/contest_run/new/recorded_run_header.dart';

/// Which source the starting run took its plan from.
enum RunPlanSource { pending, challenge, settings }

/// Why an armed replay was abandoned. A replay is never merged with the
/// settings; the run either replays exactly what was recorded or starts a
/// fresh session from the ordinary settings.
enum ReplayAbortReason {
  eventsMissing,
  headerMismatch,
  contestUnknown,

  /// An armed challenge carried values this build cannot run.
  challengeInvalid,
}

/// Mode and difficulty the plan runs with.
class RunPlanSession {
  const new({
    required this.modeId,
    required this.difficultyId,
    this.difficultySnapshot,
  });

  final String modeId;

  /// Official preset id or `custom` for a custom configuration.
  final String difficultyId;

  /// Full effective difficulty of this plan, when known.
  final DifficultySnapshot? difficultySnapshot;
}

/// The recording links of a plan: which run it replays, or why it could not.
class RunPlanReplay {
  const new({this.runId, this.abortedReason, this.abortedContestName});

  /// Non-null means the run replays the recorded answers of that run id.
  final String? runId;
  final ReplayAbortReason? abortedReason;

  /// The recording's display name, kept even when the replay is abandoned so
  /// the toast can say which session could not be replayed. A rejected
  /// challenge also carries the challenger's contest name here.
  final String? abortedContestName;
}

/// Where the run came from and what it had to abandon on the way.
class RunPlanOrigin {
  const new({
    this.source = RunPlanSource.settings,
    this.challengeTarget,
    this.replay = const RunPlanReplay(),
    this.warnings = const [],
  });

  final RunPlanSource source;

  /// Opponent snapshot when the run answers a same-seed challenge.
  final ChallengeTarget? challengeTarget;
  final RunPlanReplay replay;
  final List<String> warnings;
}

/// The resolved parameters for one `startContest` call (design §7.5).
class RunPlan {
  const new({
    required this.definition,
    required this.session,
    required this.setup,
    this.origin = const RunPlanOrigin(),
  });

  final ContestDefinition definition;
  final RunPlanSession session;

  /// Seeds, accent and locked duration of the run.
  final TrainingSetup setup;
  final RunPlanOrigin origin;

  String get contestId => definition.id;
  String get contestName => definition.name;
  String get modeId => session.modeId;
  String get difficultyId => session.difficultyId;
  DifficultySnapshot? get difficultySnapshot => session.difficultySnapshot;
  int get questionSeed => setup.seeds.questionSeed;
  int get audioSeed => setup.seeds.audioSeed;

  /// Incoming accent for this run (a challenge locks the challenger's accent).
  String get accentId => setup.accentId;

  /// Locked run duration in minutes; `0` means "use the ordinary setting".
  int get durationMinutes => setup.durationMinutes;

  ChallengeTarget? get challengeTarget => origin.challengeTarget;
  RunPlanSource get source => origin.source;
  List<String> get warnings => origin.warnings;
  String? get replayRunId => origin.replay.runId;
  ReplayAbortReason? get abortedReason => origin.replay.abortedReason;
  String? get abortedContestName => origin.replay.abortedContestName;
  bool get isReplay => replayRunId != null;
  bool get isChallenge => source == RunPlanSource.challenge;

  /// The same run, kept from the settings, after the attempted replay or
  /// challenge was abandoned.
  RunPlan aborted({
    required ReplayAbortReason reason,
    required List<String> warnings,
    String? contestName,
  }) => RunPlan(
    definition: definition,
    session: session,
    setup: setup,
    origin: RunPlanOrigin(
      source: source,
      challengeTarget: challengeTarget,
      warnings: warnings,
      replay: RunPlanReplay(
        abortedReason: reason,
        abortedContestName: contestName,
      ),
    ),
  );
}
