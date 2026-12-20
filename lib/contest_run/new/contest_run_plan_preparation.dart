import 'package:ssb_runner/contest_run/new/contest_plan_outcome.dart';
import 'package:ssb_runner/contest_run/new/contest_run_value_types.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';

/// The resolved plan plus the snapshot and recording it came from.
class ResolvedRun {
  const new({
    required this.plan,
    required this.outcome,
    required this.requestedContestId,
  });

  final RunPlan plan;

  /// What the plan consumed; applied once the run is frozen.
  final PlanOutcome outcome;

  /// Contest id the settings asked for, before an armed replay replaced it.
  final String requestedContestId;

  /// Answers of the recording, empty for every other run.
  List<TrainingRunEvent> get replayAnswers => plan.isReplay
      ? outcome.replayLog?.answers ?? const <TrainingRunEvent>[]
      : const <TrainingRunEvent>[];
}

/// The plan built from the ordinary settings, which is also the fallback of
/// an abandoned replay or challenge.
RunPlan settingsRunPlan({
  required AppSettings settings,
  required int questionSeed,
  required int audioSeed,
}) {
  final modeId = settings.contestModeId;
  final resolved = resolveSelectionDifficulty(
    settings.difficultySelection,
    modeId,
  );
  return RunPlan(
    definition: ContestRegistry.byId(settings.contestId),
    session: RunPlanSession(
      modeId: modeId,
      difficultyId: resolved.identity.presetId,
      difficultySnapshot: DifficultySnapshot.capture(resolved),
    ),
    setup: TrainingSetup(
      seeds: TrainingSeeds(questionSeed: questionSeed, audioSeed: audioSeed),
      durationMinutes: settings.contestDuration,
      accentId: settings.incomingAccent.id,
      generation: TrainingGeneration.current,
    ),
  );
}

/// Consumes the plan's armed snapshot and records the frozen seeds.
void commitResolvedRunPlan(
  AppSettings settings,
  RunPlan plan,
  PlanOutcome outcome,
) {
  applyPlanOutcome(settings, outcome);
  settings
    ..pendingQuestionSeed = null
    ..pendingAudioSeed = null
    ..questionSeed = plan.questionSeed
    ..audioSeed = plan.audioSeed;
}

/// Difficulty selection id currently committed to settings, for run logs.
String committedDifficultyId(AppSettings settings) =>
    settings.difficultySelection.presetId;
