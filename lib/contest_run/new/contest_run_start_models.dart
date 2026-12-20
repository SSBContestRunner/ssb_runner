import 'package:ssb_runner/contest_run/new/contest_run_plan_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_run_service_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_run_value_types.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';

/// Long-lived services one start attempt drives.
class ContestRunStartEngine {
  const new({
    required this.settings,
    required this.dataManager,
    required this.contestTimer,
  });

  final AppSettings settings;
  final ContestDataManager dataManager;
  final ContestTimer contestTimer;
}

/// Hooks the coordinator exposes to the start sequence.
class ContestRunStartHooks {
  const new({
    required this.reset,
    required this.adoptRun,
    required this.bindRun,
    required this.onHeaderPersisted,
  });

  /// Clears the previous run's input and event log.
  final void Function() reset;

  /// Publishes the frozen run before the armed snapshot is consumed.
  final void Function(
    TrainingRunMetadata run,
    ContestType type, {
    required bool isReplay,
  })
  adoptRun;

  /// Binds the new running manager and starts publishing its run id.
  final void Function(String runId, ContestRunningManager manager) bindRun;

  /// Reports how long the run-start header write took.
  final void Function(String runId, int elapsedMs) onHeaderPersisted;
}

/// Frozen parameters of one run, derived once from its resolved plan.
///
/// The contest type is created here so the voice policy, the scoring and the
/// exchange formatting all come from the same instance for the whole run.
class ContestRunSetup {
  const new({
    required this.mode,
    required this.difficulty,
    required this.contestType,
    required this.accentPolicy,
  });

  factory resolve({
    required RunPlan plan,
    required AppSettings settings,
    required ContestDataManager dataManager,
  }) {
    final definition = plan.definition;
    final mode = TrainingMode.fromId(plan.modeId);
    final difficulty =
        restoreSessionDifficulty(
          difficultyId: plan.difficultyId,
          modeId: mode.id,
          snapshot: plan.difficultySnapshot,
        ) ??
        resolveDifficulty(
          DifficultyPresetRegistry.defaultConfig,
          modeId: mode.id,
        );
    return ContestRunSetup(
      mode: mode,
      difficulty: difficulty,
      contestType: definition.create(
        stationCallsign: settings.stationCallsign,
        dxccManager: dataManager.dxccManager,
        stationExchange: settings.stationExchangeConfig(definition.id),
      ),
      // Session-level voice policy: fixed for the whole run, recorded with the
      // result so a replay stays traceable. A challenge locks the challenger's
      // accent; every other source uses the ordinary setting.
      accentPolicy: AccentPolicy(IncomingAccent.fromId(plan.accentId)),
    );
  }

  final TrainingMode mode;

  /// Effective difficulty frozen for this run (official or custom).
  final ResolvedDifficulty difficulty;
  final ContestType contestType;
  final AccentPolicy accentPolicy;

  /// Stable identity recorded with the run: official id or `custom`.
  String get difficultyId => difficulty.identity.presetId;

  /// Duration the run is clocked for; a challenge locks the one it carries.
  int durationMinutes(RunPlan plan, int fallback) =>
      plan.durationMinutes > 0 ? plan.durationMinutes : fallback;

  /// Frozen run snapshot, published before the armed snapshot is consumed.
  TrainingRunMetadata metadata({
    required String runId,
    required RunPlan plan,
    required int configuredDuration,
  }) => TrainingRunMetadata(
    session: _session(plan),
    environment: TrainingRunEnvironment(
      seeds: plan.setup.seeds,
      accentId: accentPolicy.accent.id,
      configuredDurationMinutes: configuredDuration,
      generation: plan.setup.generation,
    ),
    start: TrainingRunStart(
      runId: runId,
      startedAt: DateTime.now().toUtc(),
      appVersion: AppInfo.version ?? '',
    ),
    challengeTarget: plan.challengeTarget,
  );

  /// Self-describing first event of the run log.
  RecordedRunHeader header(RunPlan plan) => RecordedRunHeader(
    session: _session(plan),
    environment: TrainingRunEnvironment(
      seeds: plan.setup.seeds,
      accentId: accentPolicy.accent.id,
      generation: plan.setup.generation,
    ),
    appVersion: AppInfo.version ?? '',
    replayOfRunId: plan.replayRunId,
  );

  TrainingSession _session(RunPlan plan) => TrainingSession(
    contestId: plan.contestId,
    contestName: plan.contestName,
    modeId: mode.id,
    difficultyId: difficultyId,
  ).withSnapshot(DifficultySnapshot.capture(difficulty));
}
