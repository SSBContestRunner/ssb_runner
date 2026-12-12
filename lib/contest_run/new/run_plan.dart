import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';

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

/// The resolved parameters for one `startContest` call (design §7.5).
class RunPlan {
  const new({
    required this.definition,
    required this.modeId,
    required this.difficultyId,
    required this.questionSeed,
    required this.audioSeed,
    this.accentId = 'auto',
    this.durationMinutes = 0,
    this.challengeTarget,
    this.replayRunId,
    this.source = RunPlanSource.settings,
    this.abortedReason,
    this.abortedContestName,
    this.warnings = const [],
  });

  final ContestDefinition definition;
  final String modeId;
  final String difficultyId;
  final int questionSeed;
  final int audioSeed;

  /// Incoming accent for this run (a challenge locks the challenger's accent).
  final String accentId;

  /// Locked run duration in minutes; `0` means "use the ordinary setting".
  final int durationMinutes;

  /// Opponent snapshot when the run answers a same-seed challenge.
  final ChallengeTarget? challengeTarget;

  /// Non-null means this run replays the recorded answers of that run id.
  final String? replayRunId;
  final RunPlanSource source;
  final ReplayAbortReason? abortedReason;

  /// The recording's display name, kept even when the replay is abandoned so
  /// the toast can say which session could not be replayed. A rejected
  /// challenge also carries the challenger's contest name here.
  final String? abortedContestName;
  final List<String> warnings;

  String get contestId => definition.id;
  String get contestName => definition.name;
  bool get isReplay => replayRunId != null;
  bool get isChallenge => source == RunPlanSource.challenge;
}

/// The self-describing header written as the first event of every new run.
/// It only proves ownership of the recording; it never overrides a pending
/// replay (design §7.7).
class RecordedRunHeader {
  const new({
    required this.contestId,
    required this.contestName,
    required this.modeId,
    required this.difficultyId,
    required this.questionSeed,
    required this.audioSeed,
    this.accentId = 'auto',
    this.appVersion = '',
    this.replayOfRunId,
  });
  factory fromJson(Map<String, dynamic> json) => RecordedRunHeader(
    contestId: _stringOrUnknown(json['contestId']),
    contestName: _stringOrUnknown(json['contestName']),
    modeId: _stringOrUnknown(json['modeId']),
    difficultyId: _stringOrUnknown(json['difficultyId']),
    questionSeed: json['questionSeed'] as int? ?? 0,
    audioSeed: json['audioSeed'] as int? ?? 0,
    accentId: json['accentId'] as String? ?? 'auto',
    appVersion: json['appVersion'] as String? ?? '',
    replayOfRunId: json['replayOfRunId'] as String?,
  );

  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;
  final int questionSeed;
  final int audioSeed;
  final String accentId;
  final String appVersion;
  final String? replayOfRunId;

  Map<String, Object?> toJson() => {
    'contestId': contestId,
    'contestName': contestName,
    'modeId': modeId,
    'difficultyId': difficultyId,
    'questionSeed': questionSeed,
    'audioSeed': audioSeed,
    'accentId': accentId,
    'appVersion': appVersion,
    'replayOfRunId': replayOfRunId,
  };

  static String _stringOrUnknown(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    return unknownReplayField;
  }
}
