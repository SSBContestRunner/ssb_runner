import 'dart:async';

import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/contest_run/new/contest_run_plan_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_run_records.dart';
import 'package:ssb_runner/contest_run/new/contest_run_service_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_run_start_models.dart';
import 'package:ssb_runner/contest_run/new/contest_run_start_result.dart';
import 'package:ssb_runner/contest_run/new/contest_run_value_types.dart';
import 'package:ssb_runner/contest_run/new/contest_station_exchange.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:uuid/uuid.dart';

/// The resolved plan plus the snapshot and recording it came from.
class _ResolvedRun {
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

/// Runs one `startContest` call.
///
/// The sequence is ordered on purpose: everything that can fail is checked
/// before the armed snapshot is consumed, the run snapshot is published before
/// it is consumed so listeners never fall back to the ordinary settings, and
/// the run-start header is written without delaying the first question but
/// awaited before the call reports the run as started.
class ContestRunStarter {
  new({
    required this.engine,
    required this.records,
    required this.hooks,
    required this.callbacks,
  });

  final ContestRunStartEngine engine;
  final ContestRunRecords records;
  final ContestRunStartHooks hooks;

  /// Answer observation hooks the coordinator provides to every run.
  final ContestRunCallbacks callbacks;

  ContestDataManager get _data => engine.dataManager;
  AudioPlayer get _player => _data.audioPlayer;

  late final ContestStationExchange _exchange = ContestStationExchange(
    settings: engine.settings,
    dxccManager: _data.dxccManager,
  );

  /// Resolves the next run and starts it, or reports why it was blocked.
  Future<RunStartResult> start() async {
    final runId = const Uuid().v4();
    _player.setLatencyOrigin(DateTime.now());
    resetAudioLoadStats();
    hooks.reset();

    final resolved = await _resolve();
    final blocked = _preflight(resolved);
    if (blocked != null) {
      return blocked;
    }
    await _launch(runId, resolved);
    return RunStartResult.fromPlan(
      started: true,
      plan: resolved.plan,
      notices: resolved.plan.warnings,
    );
  }

  /// Resolves what the next run actually uses, including an abandoned replay.
  Future<_ResolvedRun> _resolve() async {
    final pendingReplay = engine.settings.pendingReplay;
    final pendingChallenge = engine.settings.pendingChallenge;
    final replayLog = await _loadReplayLog(pendingReplay?.runId);

    final generatedSeed = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
    final questionSeed = _questionSeed(generatedSeed);
    final audioSeed = resolveAudioSeed(
      engine.settings,
      pendingReplay,
      questionSeed,
    );
    final plan = RunPlanResolver.resolve(
      settingsPlan: _settingsPlan(questionSeed, audioSeed),
      pendingReplay: pendingReplay,
      pendingChallenge: pendingChallenge,
      replayLog: replayLog,
    );
    return _ResolvedRun(
      plan: plan,
      outcome: PlanOutcome(
        plan: plan,
        pendingReplay: pendingReplay,
        pendingChallenge: pendingChallenge,
        replayLog: replayLog,
      ),
      requestedContestId: engine.settings.contestId,
    );
  }

  int _questionSeed(int generated) =>
      engine.settings.pendingQuestionSeed ??
      (engine.settings.lockQuestionSeed
          ? (engine.settings.questionSeed ?? generated)
          : generated);

  /// The plan built from the ordinary settings, which is also the fallback of
  /// an abandoned replay or challenge.
  RunPlan _settingsPlan(int questionSeed, int audioSeed) => RunPlan(
    definition: ContestRegistry.byId(engine.settings.contestId),
    session: RunPlanSession(
      modeId: engine.settings.contestModeId,
      difficultyId: engine.settings.difficulty.id,
    ),
    setup: TrainingSetup(
      seeds: TrainingSeeds(questionSeed: questionSeed, audioSeed: audioSeed),
      durationMinutes: engine.settings.contestDuration,
      accentId: engine.settings.incomingAccent.id,
      generation: TrainingGeneration.current,
    ),
  );

  Future<ReplayLog?> _loadReplayLog(String? runId) async {
    if (runId == null) {
      return null;
    }
    try {
      return await records.loadRunLog(runId);
    } on Object catch (error, stackTrace) {
      // A missing log is an abort condition, not a silent seed fallback: the
      // resolver turns it into a settings run with an explicit notice.
      log
        ..warn(
          'replay log unavailable; the replay will be abandoned',
          tag: 'contest',
          fields: {'replayRunId': runId},
        )
        ..error(
          'failed to load replay log',
          tag: 'contest',
          error: CaughtError(error, stackTrace),
        );
    }
    return null;
  }

  /// The checks that can block a start. The armed snapshot stays untouched
  /// until every one of them has passed.
  RunStartResult? _preflight(_ResolvedRun resolved) {
    final plan = resolved.plan;
    if (_callsignPoolIsEmpty(resolved)) {
      log.warn(
        'Cannot start training with an empty callsign pool',
        tag: 'contest',
        fields: {'replayRunId': plan.replayRunId},
      );
      return RunStartResult.fromPlan(
        started: false,
        plan: plan,
        notices: const ['callsign_pool_empty'],
      );
    }
    final exchangeErrors = _exchange.errorsFor(plan);
    if (exchangeErrors.isEmpty) {
      return null;
    }
    log.warn(
      'Cannot start training: station exchange is incomplete',
      tag: 'contest',
      fields: {'contestId': plan.contestId, 'issues': exchangeErrors},
    );
    return RunStartResult.fromPlan(
      started: false,
      plan: plan,
      notices: exchangeErrors,
    );
  }

  bool _callsignPoolIsEmpty(_ResolvedRun resolved) {
    if (resolved.replayAnswers.isNotEmpty) {
      return false;
    }
    return !_data.callsignLoader.callSigns.any(
      (call) => normalizeCallsign(call).isNotEmpty,
    );
  }

  /// Freezes the run, starts its audio and binds its live manager.
  Future<void> _launch(String runId, _ResolvedRun resolved) async {
    final plan = resolved.plan;
    final setup = ContestRunSetup.resolve(
      plan: plan,
      settings: engine.settings,
      dataManager: _data,
    );
    final duration = setup.durationMinutes(
      plan,
      engine.settings.contestDuration,
    );
    final replaySource = _replaySource(resolved);

    // Freeze the run snapshot before consuming the armed snapshot. Clearing a
    // challenge bumps settingsRevision synchronously, so listeners must already
    // be able to read this run through `activeRun`.
    hooks.adoptRun(
      setup.metadata(runId: runId, plan: plan, configuredDuration: duration),
      setup.contestType,
      isReplay: replaySource != null,
    );
    _commitPlan(resolved);
    _logStarted(runId, resolved, setup, isReplay: replaySource != null);
    _writeHeader(runId, plan, setup);
    _startAudio(plan, setup);
    // Reset the clock before the first answer is generated so the logged
    // elapsed time starts at zero.
    engine.contestTimer.start(duration);
    hooks.bindRun(runId, _createManager(runId, plan, setup, replaySource));
    await records.flushHeader();
  }

  ReplayAnswerSource? _replaySource(_ResolvedRun resolved) {
    if (!resolved.plan.isReplay) {
      return null;
    }
    final recording = ReplayAnswerSource.fromEvents(resolved.replayAnswers);
    return recording.length > 0 ? recording : null;
  }

  void _commitPlan(_ResolvedRun resolved) {
    applyPlanOutcome(engine.settings, resolved.outcome);
    engine.settings
      ..pendingQuestionSeed = null
      ..pendingAudioSeed = null
      ..questionSeed = resolved.plan.questionSeed
      ..audioSeed = resolved.plan.audioSeed;
  }

  /// Starts the header write without blocking the first question; any later
  /// event write awaits it, so the log order never changes.
  void _writeHeader(String runId, RunPlan plan, ContestRunSetup setup) {
    final watch = Stopwatch()..start();
    final write = records.startHeader(runId, setup.header(plan));
    unawaited(
      write.then(
        (_) => hooks.onHeaderPersisted(runId, watch.elapsedMilliseconds),
      ),
    );
  }

  void _startAudio(RunPlan plan, ContestRunSetup setup) {
    _player.setTrainingProfile(
      AudioTrainingProfile(
        difficulty: setup.difficulty,
        seeds: plan.setup.seeds,
        volume: engine.settings.audioVolume,
        mode: setup.mode,
      ),
    );
    unawaited(_player.startPlay());
    // Warm the clips this session is most likely to need without delaying the
    // first question.
    unawaited(
      _data.audioLoader.warmUp(
        AudioWarmUpRequest(
          accentDirs: _warmUpDirs(setup.accentPolicy),
          phonicType: engine.settings.phonicType,
        ),
      ),
    );
  }

  /// Auto mode warms every voice. A pinned accent only needs Global and
  /// its own set.
  List<String> _warmUpDirs(AccentPolicy policy) {
    final pinned = policy.accent.assetDir;
    if (pinned == null) {
      return const ['Global', 'US', 'UK', 'JP', 'IN', 'RU', 'CN'];
    }
    return pinned == 'Global' ? const ['Global'] : ['Global', pinned];
  }

  void _logStarted(
    String runId,
    _ResolvedRun resolved,
    ContestRunSetup setup, {
    required bool isReplay,
  }) {
    final plan = resolved.plan;
    final header = resolved.outcome.replayLog?.header?.session;
    log.info(
      'Training started',
      tag: 'contest',
      fields: {
        'runId': runId,
        'requestedContestId': resolved.requestedContestId,
        'effectiveContestId': plan.contestId,
        'planSource': plan.source.name,
        'mode': setup.mode.id,
        'difficulty': setup.difficulty.id,
        'questionSeed': plan.questionSeed,
        'audioSeed': plan.audioSeed,
        'replayRunId': plan.replayRunId,
        'recordedContestId': header?.contestId,
        'recordedModeId': header?.modeId,
        'recordedDifficultyId': header?.difficultyId,
        'replayAbortedReason': plan.abortedReason?.name,
        'committedContestId': engine.settings.contestId,
        'committedModeId': engine.settings.contestModeId,
        'committedDifficultyId': engine.settings.difficulty.id,
        'answerSource': isReplay ? 'recorded-replay' : 'live',
        'recordedAnswerCount': resolved.replayAnswers.length,
      },
    );
  }

  ContestRunningManager _createManager(
    String runId,
    RunPlan plan,
    ContestRunSetup setup,
    ReplayAnswerSource? replaySource,
  ) => createContestRunManager(
    ContestRunSpec(
      runId: runId,
      mode: setup.mode,
      difficulty: setup.difficulty,
      seeds: plan.setup.seeds,
    ),
    ContestEngineDeps(
      contestType: setup.contestType,
      contestTimer: engine.contestTimer,
      dataManager: _data,
      accentPolicy: setup.accentPolicy,
    ),
    ContestRunCallbacks(
      answers: ContestRunAnswerCallbacks(
        answerSource: replaySource,
        onAnswerGenerated: callbacks.answers.onAnswerGenerated,
        onAnswersExhausted: callbacks.answers.onAnswersExhausted,
      ),
      skipPolicy: plan.isChallenge ? SkipPolicy.discard : SkipPolicy.requeue,
    ),
  );
}
