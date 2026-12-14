import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/common/normalize_callsign.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_running_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/new/run_plan_resolver.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/lifecycle/widgets_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/replay_answer_source.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:uuid/uuid.dart';

/// Lifecycle of a timed run. [resuming] is the 3-2-1 window before a paused
/// run continues; audio and the clock stay frozen until it completes.
enum ContestSessionPhase { idle, running, paused, resuming }

class ContestManager {
  new({required ContestDataManager contestDataManager})
    : _contestDataManager = contestDataManager {
    contestDataManager.appSettings.contestRunningCheck = () => isContestRunning;
  }

  final ContestDataManager _contestDataManager;

  late final ContestTimer contestTimer = ContestTimer(
    onContestEnd: () {
      stopContest(reason: 'duration_elapsed');
    },
  );

  String _currentContestRunId = '';
  final _contestRunIdStreamController = StreamController<String>.broadcast();

  Stream<String> get contestRunIdStream => _contestRunIdStreamController.stream;

  late final AppDatabase _appDatabase = _contestDataManager.appDatabase;

  /// Shared database used by the history backup and restore entry.
  AppDatabase get database => _appDatabase;

  ContestRunningManager? contestRunningManager;

  bool _isContestRunning = false;
  final _isContestRunningStreamController = StreamController<bool>.broadcast();

  Stream<bool> get isContestRunningStream =>
      _isContestRunningStreamController.stream;

  bool get isContestRunning => _isContestRunning;

  ContestSessionPhase _sessionPhase = ContestSessionPhase.idle;
  final _sessionPhaseStreamController =
      StreamController<ContestSessionPhase>.broadcast();

  Stream<ContestSessionPhase> get sessionPhaseStream =>
      _sessionPhaseStreamController.stream;

  ContestSessionPhase get sessionPhase => _sessionPhase;

  void _setSessionPhase(ContestSessionPhase phase, {String reason = ''}) {
    if (_sessionPhase == phase) {
      return;
    }
    final previous = _sessionPhase;
    _sessionPhase = phase;
    log.info(
      'session phase',
      tag: 'contest',
      fields: {
        'from': previous.name,
        'to': phase.name,
        if (reason.isNotEmpty) 'reason': reason,
      },
    );
    _sessionPhaseStreamController.sink.add(phase);
  }

  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;
  late final ContestInputHandler _contestInputHandler =
      _contestDataManager.inputHandler;

  AudioLoader get audioLoader => _contestDataManager.audioLoader;

  AudioPlayer get audioPlayer => _audioPlayer;

  AppSettings get appSettings => _contestDataManager.appSettings;

  final _contestTypeStreamController =
      StreamController<ContestType>.broadcast();

  Stream<ContestType> get contestTypeStream =>
      _contestTypeStreamController.stream;

  final _reviewStreamController =
      StreamController<TrainingRunReview>.broadcast();
  Stream<TrainingRunReview> get reviewStream => _reviewStreamController.stream;

  TrainingRunMetadata? _activeRun;
  ContestType? _activeContestType;

  /// Frozen parameters of the live run. This is the single source of truth
  /// for every UI that must keep showing the run's own settings after an
  /// armed challenge or replay has been consumed at start.
  TrainingRunMetadata? get activeRun => _activeRun;

  /// Whether the live run answered a same-seed challenge.
  bool get isActiveChallenge => _activeRun?.challengeTarget != null;

  /// Contest type of the latest run; kept after the run stops so the QSO
  /// replay can restore the serial's spoken form.
  ContestType? get contestType => _activeContestType;
  final List<TrainingRunEvent> _eventLog = [];
  String _answerSourceName = 'live';

  /// The run-start header write, kept out of the audio start path but awaited
  /// before any later event is inserted so the log order never changes.
  Future<void>? _pendingRunStartWrite;

  void _recordAnswer(ContestAnswer answer) {
    log.info(
      'Answer served',
      tag: 'contest.answer',
      fields: {
        'runId': _activeRun?.runId,
        'questionIndex': _eventLog.length + 1,
        'answerSource': _answerSourceName,
        'elapsedMs': contestTimer.elapseTime.inMilliseconds,
        'call': answer.callSign,
        'exchange': answer.exchange,
        'pileupCallsigns': answer.pileupCallsigns,
        if (answer.pileupExchanges.length > 1)
          'pileupExchanges': answer.pileupExchanges,
      },
    );
    _eventLog.add(
      TrainingRunEvent(
        elapsedMs: contestTimer.elapseTime.inMilliseconds,
        type: 'answer',
        callsign: answer.callSign,
        exchange: answer.exchange,
        pileupCallsigns: answer.pileupCallsigns,
        pileupExchanges: answer.pileupExchanges,
        modeId: answer.mode.id,
      ),
    );
  }

  Future<RunStartResult> startContest() async {
    final requestedAt = DateTime.now();
    _audioPlayer.setLatencyOrigin(requestedAt);
    resetAudioLoadStats();
    final runId = const Uuid().v4();

    _contestInputHandler.clear();
    _eventLog.clear();

    final settings = _contestDataManager.appSettings;
    final pendingReplay = settings.pendingReplay;
    final pendingChallenge = settings.pendingChallenge;
    final requestedContestId = settings.contestId;
    final requestedModeId = settings.contestModeId;
    final requestedDifficultyId = settings.difficulty.id;

    ReplayLog? replayLog;
    if (pendingReplay != null) {
      try {
        replayLog = await _loadRunLog(pendingReplay.runId);
      } on Object catch (error, stackTrace) {
        // A missing log is an abort condition, not a silent seed fallback: the
        // resolver turns it into a settings run with an explicit notice.
        log
          ..warn(
            'replay log unavailable; the replay will be abandoned',
            tag: 'contest',
            fields: {'replayRunId': pendingReplay.runId},
          )
          ..error(
            'failed to load replay log',
            tag: 'contest',
            error: CaughtError(error, stackTrace),
          );
      }
    }

    final generatedSeed = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
    // The resolver fills a replay from the pending snapshot and a settings run
    // (including an abandoned replay) from these ordinary seeds.
    final settingsQuestionSeed =
        settings.pendingQuestionSeed ??
        (settings.lockQuestionSeed
            ? (settings.questionSeed ?? generatedSeed)
            : generatedSeed);
    final settingsAudioSeed = _resolveAudioSeed(
      settings,
      pendingReplay,
      settingsQuestionSeed,
    );

    final plan = RunPlanResolver.resolve(
      pendingReplay: pendingReplay,
      pendingChallenge: pendingChallenge,
      replayLog: replayLog,
      settingsContestId: requestedContestId,
      settingsModeId: requestedModeId,
      settingsDifficultyId: requestedDifficultyId,
      settingsAccentId: settings.incomingAccent.id,
      settingsDurationMinutes: settings.contestDuration,
      questionSeed: settingsQuestionSeed,
      audioSeed: settingsAudioSeed,
    );
    final questionSeed = plan.questionSeed;
    final audioSeed = plan.audioSeed;

    final replayAnswers = plan.isReplay
        ? (replayLog?.answers ?? const <TrainingRunEvent>[])
        : const <TrainingRunEvent>[];

    // Pre-flight: pending and ordinary settings stay untouched until every
    // check that can fail has passed.
    final callsignPoolEmpty = !_contestDataManager.callsignLoader.callSigns.any(
      (call) => normalizeCallsign(call).isNotEmpty,
    );
    if (callsignPoolEmpty && replayAnswers.isEmpty) {
      log.warn(
        'Cannot start training with an empty callsign pool',
        tag: 'contest',
        fields: {'replayRunId': plan.replayRunId},
      );
      return RunStartResult(
        started: false,
        source: plan.source,
        abortedReason: plan.abortedReason,
        replayContestName: plan.abortedContestName,
        notices: const ['callsign_pool_empty'],
      );
    }

    final exchangeErrors = _stationExchangeErrors(plan);
    if (exchangeErrors.isNotEmpty) {
      log.warn(
        'Cannot start training: station exchange is incomplete',
        tag: 'contest',
        fields: {'contestId': plan.contestId, 'issues': exchangeErrors},
      );
      return RunStartResult(
        started: false,
        source: plan.source,
        abortedReason: plan.abortedReason,
        replayContestName: plan.abortedContestName,
        notices: exchangeErrors,
      );
    }

    final definition = plan.definition;
    final dxccManager = _contestDataManager.dxccManager;
    final mode = TrainingMode.fromId(plan.modeId);
    final difficulty = TrainingDifficulty.fromId(plan.difficultyId);
    final contestType = definition.create(
      stationCallsign: settings.stationCallsign,
      dxccManager: dxccManager,
      stationExchange: settings.stationExchangeConfig(definition.id),
    );
    // Session-level voice policy: fixed for the whole run, recorded with the
    // result so a replay stays traceable. A challenge locks the challenger's
    // accent; every other source uses the ordinary setting.
    final accentPolicy = AccentPolicy(IncomingAccent.fromId(plan.accentId));

    // Freeze the run snapshot before consuming the armed snapshot. Clearing a
    // challenge bumps settingsRevision synchronously, so listeners must already
    // be able to read this run through `activeRun` to avoid a one-frame fallback
    // to ordinary settings.
    _activeRun = TrainingRunMetadata(
      runId: runId,
      contestId: definition.id,
      contestName: definition.name,
      modeId: mode.id,
      difficultyId: difficulty.id,
      questionSeed: questionSeed,
      audioSeed: audioSeed,
      accentId: accentPolicy.accent.id,
      appVersion: AppInfo.version ?? '',
      configuredDurationMinutes: plan.durationMinutes > 0
          ? plan.durationMinutes
          : settings.contestDuration,
      challengeTarget: plan.challengeTarget,
      startedAt: DateTime.now().toUtc(),
    );
    _activeContestType = contestType;

    _applyPlanOutcome(
      settings: settings,
      plan: plan,
      pendingReplay: pendingReplay,
      pendingChallenge: pendingChallenge,
      replayLog: replayLog,
    );

    settings
      ..pendingQuestionSeed = null
      ..pendingAudioSeed = null
      ..questionSeed = questionSeed
      ..audioSeed = audioSeed;

    final recording = plan.isReplay
        ? ReplayAnswerSource.fromEvents(replayAnswers)
        : null;
    final replaySource = recording != null && recording.length > 0
        ? recording
        : null;
    _answerSourceName = replaySource != null ? 'recorded-replay' : 'live';

    log.info(
      'Training started',
      tag: 'contest',
      fields: {
        'runId': runId,
        'requestedContestId': requestedContestId,
        'effectiveContestId': definition.id,
        'planSource': plan.source.name,
        'mode': mode.id,
        'difficulty': difficulty.id,
        'questionSeed': questionSeed,
        'audioSeed': audioSeed,
        'replayRunId': plan.replayRunId,
        'recordedContestId': replayLog?.header?.contestId,
        'recordedModeId': replayLog?.header?.modeId,
        'recordedDifficultyId': replayLog?.header?.difficultyId,
        'replayAbortedReason': plan.abortedReason?.name,
        'committedContestId': settings.contestId,
        'committedModeId': settings.contestModeId,
        'committedDifficultyId': settings.difficulty.id,
        'answerSource': _answerSourceName,
        'recordedAnswerCount': replayAnswers.length,
      },
    );

    // The run-start header is the first event of the log, but it must not delay
    // the first question. Keep it pending and await it before any event write
    // so ordering is preserved.
    final headerWatch = Stopwatch()..start();
    _pendingRunStartWrite =
        _persistRunStartHeader(
          runId,
          RecordedRunHeader(
            contestId: definition.id,
            contestName: definition.name,
            modeId: mode.id,
            difficultyId: difficulty.id,
            questionSeed: questionSeed,
            audioSeed: audioSeed,
            accentId: accentPolicy.accent.id,
            appVersion: AppInfo.version ?? '',
            replayOfRunId: plan.replayRunId,
          ),
        ).then((_) {
          final elapsed = headerWatch.elapsedMilliseconds;
          if (_activeRun?.runId == runId) {
            _audioPlayer.recordDbHeaderMs(elapsed);
          }
          log.info(
            'run-start header persisted',
            tag: 'audio.latency',
            fields: <String, Object?>{'runId': runId, 'dbHeaderMs': elapsed},
          );
        });

    _audioPlayer.setTrainingProfile(
      AudioTrainingProfile.fromDifficulty(
        difficulty: difficulty,
        volume: settings.audioVolume,
        questionSeed: questionSeed,
        audioSeed: audioSeed,
        mode: mode,
      ),
    );
    unawaited(_audioPlayer.startPlay());

    // Warm the clips this session is most likely to need without delaying the
    // first question. Auto accent can draw any of the six voices, so cover all
    // of them; a pinned accent only needs Global plus its own set.
    final pinnedAccent = accentPolicy.accent.assetDir;
    unawaited(
      _contestDataManager.audioLoader.warmUp(
        accentDirs: pinnedAccent == null
            ? const <String>['Global', 'US', 'UK', 'JP', 'IN', 'RU']
            : pinnedAccent == 'Global'
            ? const <String>['Global']
            : <String>['Global', pinnedAccent],
        phonicType: settings.phonicType,
      ),
    );

    // Reset the clock before the first answer is generated so the logged
    // elapsed time starts at zero. A challenge locks the duration it was
    // created with; an ordinary run follows the setting.
    final durationInMinutes = plan.durationMinutes > 0
        ? plan.durationMinutes
        : settings.contestDuration;
    contestTimer.start(durationInMinutes);

    _contestTypeStreamController.sink.add(contestType);
    contestRunningManager = _createContestRunningManager(
      runId,
      contestType,
      mode: mode,
      difficulty: difficulty,
      seed: questionSeed,
      answerSource: replaySource,
      accentPolicy: accentPolicy,
    );

    // Emit the run id only once the new running manager is in place: listeners
    // (score area, QSO list) immediately bind to `contestRunningManager`, and
    // replay loading above is asynchronous, so an early emit would bind them to
    // the previous run.
    _contestRunIdStreamController.sink.add(runId);

    _currentContestRunId = runId;
    _isContestRunning = true;
    _isContestRunningStreamController.sink.add(true);
    _setSessionPhase(ContestSessionPhase.running);

    // Audio and the first question no longer wait for the header, but the run
    // is not reported as started until the row is in place: later event writes
    // then keep their original order without a hidden race.
    final pendingHeader = _pendingRunStartWrite;
    if (pendingHeader != null) {
      await pendingHeader;
      _pendingRunStartWrite = null;
    }

    return RunStartResult(
      started: true,
      source: plan.source,
      abortedReason: plan.abortedReason,
      replayContestName: plan.abortedContestName,
      notices: plan.warnings,
    );
  }

  int _resolveAudioSeed(
    AppSettings settings,
    PendingReplay? pendingReplay,
    int settingsQuestionSeed,
  ) {
    if (settings.pendingAudioSeed != null) {
      return settings.pendingAudioSeed!;
    }
    if (settings.lockAudioSeed) {
      return settings.audioSeed ?? settingsQuestionSeed;
    }
    if (pendingReplay == null) {
      // Ordinary run with a fresh random audio seed: claim the idle-prewarmed
      // candidate so the already-rendered floor matches this run exactly. The
      // claimed seed is still recorded in the metadata and event log, so a
      // replay stays bit-identical (design §2.1.1).
      return noiseBedPrewarmer.claimAudioSeed(settings.difficulty) ??
          settingsQuestionSeed;
    }
    return settingsQuestionSeed;
  }

  void _applyPlanOutcome({
    required AppSettings settings,
    required RunPlan plan,
    required PendingReplay? pendingReplay,
    required PendingChallenge? pendingChallenge,
    required ReplayLog? replayLog,
  }) {
    if (plan.abortedReason != null) {
      if (plan.abortedReason == ReplayAbortReason.challengeInvalid) {
        settings.clearPendingChallenge();
      } else {
        settings.clearPendingReplay();
      }
      log.info(
        'contest.replay.abort',
        tag: 'contest',
        fields: {
          'reason': plan.abortedReason!.name,
          'pendingContestId': pendingReplay?.contestId,
          'pendingModeId': pendingReplay?.modeId,
          'pendingDifficultyId': pendingReplay?.difficultyId,
          'challengeContestId': pendingChallenge?.contestId,
          'challengeModeId': pendingChallenge?.modeId,
          'challengeDifficultyId': pendingChallenge?.difficultyId,
          'recordedContestId': replayLog?.header?.contestId,
          'recordedModeId': replayLog?.header?.modeId,
          'recordedDifficultyId': replayLog?.header?.difficultyId,
          'fallbackContestId': plan.contestId,
        },
      );
    } else if (plan.source == RunPlanSource.pending) {
      // Only a verified replay turns the pending snapshot into ordinary
      // settings. One bump covers all three values plus the cleared snapshot.
      settings.commitRunSpec(plan);
    } else if (plan.source == RunPlanSource.challenge) {
      // A challenge never overwrites the ordinary settings; only the armed
      // snapshot is consumed so it cannot drive the run twice.
      settings.clearPendingChallenge();
    }
  }

  List<String> _stationExchangeErrors(RunPlan plan) {
    final settings = _contestDataManager.appSettings;
    final callsign = settings.stationCallsign;
    // Without a callsign the exchange cannot be derived; the readiness gate in
    // the UI reports that separately, so this pre-flight stays quiet.
    if (callsign.isEmpty) return const [];
    final exchangePlan = plan.definition.myExchangePlan(
      stationCallsign: callsign,
      dxccManager: _contestDataManager.dxccManager,
    );
    return [
      for (final error in validateStationExchangeAll(
        plan: exchangePlan,
        config: settings.stationExchangeConfig(plan.definition.id),
        stationCallsign: callsign,
        dxccManager: _contestDataManager.dxccManager,
      ))
        'exchange_${error.field.id}',
    ];
  }

  ContestRunningManager _createContestRunningManager(
    String runId,
    ContestType contestType, {
    required TrainingMode mode,
    required TrainingDifficulty difficulty,
    required int seed,
    required AccentPolicy accentPolicy,
    AnswerSource? answerSource,
  }) {
    return ContestRunningManager(
      spec: ContestRunSpec(
        runId: runId,
        mode: mode,
        difficulty: difficulty,
        seed: seed,
      ),
      deps: ContestEngineDeps(
        contestType: contestType,
        contestTimer: contestTimer,
        dataManager: _contestDataManager,
        accentPolicy: accentPolicy,
      ),
      callbacks: ContestRunCallbacks(
        answerSource: answerSource,
        onAnswerGenerated: _recordAnswer,
        onAnswersExhausted: (reason) => stopContest(reason: reason),
      ),
      lifecycle: WidgetsAppLifecyclePort(),
    );
  }

  /// Freezes the run. Pause and resume are button-only: no keyboard shortcut
  /// exists by design.
  ///
  /// [reason] separates an explicit button press from the automatic pause the
  /// browser forces while the run is hidden; both lock text entry, so the log
  /// has to say which one happened.
  void pauseContest({String reason = 'button'}) {
    if (_sessionPhase != ContestSessionPhase.running) {
      return;
    }
    log.info(
      'Training paused',
      tag: 'contest',
      fields: {
        'reason': reason,
        'elapsedMs': contestTimer.elapseTime.inMilliseconds,
      },
    );
    _setSessionPhase(ContestSessionPhase.paused, reason: reason);
    contestTimer.pause();
    contestRunningManager?.pause();
  }

  /// Enters the 3-2-1 window. Audio and the clock stay frozen until
  /// [completeResume] runs, so the countdown never counts as practice time.
  void beginResume() {
    if (_sessionPhase != ContestSessionPhase.paused) {
      return;
    }
    _setSessionPhase(ContestSessionPhase.resuming);
  }

  /// Ends the countdown (finished or skipped) and continues from the pause
  /// point. No rewind, no replay, no re-enqueue.
  void completeResume() {
    if (_sessionPhase != ContestSessionPhase.resuming) {
      return;
    }
    log.info(
      'Training resumed',
      tag: 'contest',
      fields: {
        'pausedMs': contestTimer.pausedDurationIncludingCurrent.inMilliseconds,
        'pauseCount': contestTimer.pauseCount,
      },
    );
    _setSessionPhase(ContestSessionPhase.running);
    contestRunningManager?.resume();
    contestTimer.resume();
  }

  void stopContest({String reason = 'stopped'}) {
    if (!_isContestRunning) {
      return;
    }

    final run = _activeRun;
    final contestType = _activeContestType;
    // Clear the live snapshot before any end-of-run event reaches listeners,
    // so every subscriber reads `activeRun == null` on the very same frame the
    // session goes idle and falls back to ordinary settings.
    _activeRun = null;
    log.info(
      'Training stopped',
      tag: 'contest',
      fields: {
        'runId': run?.runId,
        'elapsedMs': contestTimer.elapseTime.inMilliseconds,
        'answerCount': _eventLog.length,
        'reason': reason,
      },
    );

    contestTimer.stop();
    contestRunningManager?.stop();

    _audioPlayer
      ..setTrainingProfile(null)
      ..stopPlay();

    _isContestRunning = false;
    _isContestRunningStreamController.sink.add(false);
    _setSessionPhase(ContestSessionPhase.idle);

    // Prepare the next run's floor while the app sits on standby.
    _prepareNoiseBedForNextRun();

    if (run != null && contestType != null) {
      // Snapshot and clear now, then persist before announcing the review: the
      // review stream is what callers and tests treat as "run fully saved".
      final events = List<TrainingRunEvent>.of(_eventLog);
      _eventLog.clear();
      unawaited(_finishRun(run, contestType, reason, events));
    }
  }

  /// Prerenders the receiver floor for the next run while standby is idle.
  ///
  /// Mirrors the seed rules in [startContest]: an armed replay and a
  /// one-shot/locked seed are known ahead of time, otherwise a fresh random
  /// candidate is prepared and offered to the next run.
  void _prepareNoiseBedForNextRun() {
    final settings = appSettings;
    final challenge = settings.pendingChallenge;
    final replay = settings.pendingReplay;
    final TrainingDifficulty difficulty;
    final int? audioSeed;
    if (challenge != null && challenge.hasKnownDifficulty) {
      difficulty = TrainingDifficulty.fromId(challenge.difficultyId);
      audioSeed = challenge.audioSeed;
    } else {
      difficulty = replay != null && replay.hasKnownDifficulty
          ? TrainingDifficulty.fromId(replay.difficultyId)
          : settings.difficulty;

      if (replay != null && replay.hasKnownDifficulty) {
        audioSeed = replay.audioSeed;
      } else if (settings.pendingAudioSeed != null) {
        audioSeed = settings.pendingAudioSeed;
      } else if (settings.lockAudioSeed) {
        audioSeed = settings.audioSeed ?? settings.questionSeed;
      } else {
        audioSeed = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
      }
    }
    if (audioSeed == null) {
      return;
    }
    unawaited(
      noiseBedPrewarmer.prepare(
        difficulty: difficulty,
        audioSeed: audioSeed,
        isAudioActive: _audioPlayer.isPlaying,
      ),
    );
  }

  Future<void> _finishRun(
    TrainingRunMetadata run,
    ContestType contestType,
    String endReason,
    List<TrainingRunEvent> events,
  ) async {
    await _persistEventLog(run.runId, events);
    await _saveReview(run, contestType, endReason: endReason);
  }

  Future<void> _persistEventLog(
    String runId,
    List<TrainingRunEvent> events,
  ) async {
    if (events.isEmpty) {
      return;
    }
    // Preserve the original ordering: run-start is always the first row.
    final pending = _pendingRunStartWrite;
    if (pending != null) {
      await pending;
      _pendingRunStartWrite = null;
    }
    final createdAtUtc = DateTime.now().toUtc().millisecondsSinceEpoch;
    try {
      await _appDatabase.transaction(() async {
        for (final event in events) {
          await _appDatabase
              .into(_appDatabase.eventLogTable)
              .insert(
                EventLogTableCompanion.insert(
                  runId: runId,
                  elapsedMs: event.elapsedMs,
                  eventType: event.type,
                  payload: jsonEncode(event.toJson()),
                  createdAtUtc: createdAtUtc,
                ),
              );
        }
      });
    } on Object catch (error, stackTrace) {
      log.error(
        'failed to persist training event log',
        tag: 'contest',
        error: CaughtError(error, stackTrace),
      );
    }
  }

  /// Loads a recording's answers and, when present, its run-start header.
  /// The header is parsed from the same event log with no schema change.
  Future<ReplayLog> _loadRunLog(String runId) async {
    final rows =
        await (_appDatabase.eventLogTable.select()
              ..where((row) => row.runId.equals(runId))
              ..orderBy([(row) => OrderingTerm.asc(row.id)]))
            .get();
    final answers = <TrainingRunEvent>[];
    RecordedRunHeader? header;
    for (final row in rows) {
      final json = jsonDecode(row.payload) as Map<String, dynamic>;
      if (row.eventType == 'run-start') {
        header ??= RecordedRunHeader.fromJson(json);
      } else {
        answers.add(TrainingRunEvent.fromJson(json));
      }
    }
    return ReplayLog(answers: answers, header: header);
  }

  /// Writes the self-describing header as the first event of a new run. A
  /// failure is downgraded to a warning: it must never block a session.
  Future<void> _persistRunStartHeader(
    String runId,
    RecordedRunHeader header,
  ) async {
    try {
      await _appDatabase
          .into(_appDatabase.eventLogTable)
          .insert(
            EventLogTableCompanion.insert(
              runId: runId,
              elapsedMs: 0,
              eventType: 'run-start',
              payload: jsonEncode(header.toJson()),
              createdAtUtc: DateTime.now().toUtc().millisecondsSinceEpoch,
            ),
          );
    } on Object catch (error, stackTrace) {
      log
        ..warn(
          'failed to persist the run-start header',
          tag: 'contest',
          fields: {'runId': runId, 'contestId': header.contestId},
        )
        ..error(
          'failed to persist the run-start header',
          tag: 'contest',
          error: CaughtError(error, stackTrace),
        );
    }
  }

  Future<void> _saveReview(
    TrainingRunMetadata run,
    ContestType contestType, {
    required String endReason,
  }) async {
    final qsos =
        await (_appDatabase.qsoTable.select()
              ..where((row) => row.runId.equals(run.runId)))
            .get();
    final review = TrainingRunReview.fromQsos(
      metadata: run,
      qsos: qsos,
      score: contestType.scoreCalculator.calculateScore(qsos).score,
      endReason: endReason,
      pauseCount: contestTimer.pauseCount,
      pausedDuration: contestTimer.pausedDuration,
    );
    final firstSession = _contestDataManager.appSettings.sessionHistory.isEmpty;
    _contestDataManager.appSettings.saveSessionReview(review);
    if (firstSession) {
      // The first saved session is the best moment to suggest a backup: there
      // is something to lose, and the list is still small.
      backupReminderRevision.value++;
    }
    _reviewStreamController.add(review);
  }

  /// The operator's own exchange for the 1-based [qsoNumber].
  ///
  /// While a session runs it uses the contest type frozen at start (identical
  /// to what is actually transmitted); on standby it previews the next session
  /// from the current contest, callsign and station settings.
  String myExchangeFor(int qsoNumber) {
    final active = _activeContestType;
    if (_isContestRunning && active != null) {
      return active.buildMyExchange(qsoNumber);
    }

    final settings = _contestDataManager.appSettings;
    final dxccManager = _contestDataManager.dxccManager;
    // Standby previews the effective contest: an armed replay shows the
    // recording's contest while the ordinary settings stay untouched.
    final definition = ContestRegistry.byId(settings.effectiveContestId);
    final plan = definition.myExchangePlan(
      stationCallsign: settings.stationCallsign,
      dxccManager: dxccManager,
    );
    return buildMyExchangeText(
      plan: plan,
      config: settings.stationExchangeConfig(definition.id),
      stationCallsign: settings.stationCallsign,
      dxccManager: dxccManager,
      qsoNumber: qsoNumber,
    );
  }

  Future<int> countCurrentRunQso() async {
    final qsos =
        await (_appDatabase.qsoTable.select()
              ..where((row) => row.runId.equals(_currentContestRunId)))
            .get();
    return uniqueQsos(qsos).length;
  }

  Future<List<int>> recentCurrentRunQsoTimes({int limit = 6}) async {
    final qsos =
        await (_appDatabase.qsoTable.select()
              ..where((row) => row.runId.equals(_currentContestRunId))
              ..orderBy([(row) => OrderingTerm.asc(row.utcInSeconds)]))
            .get();
    return uniqueQsos(qsos)
        .map((qso) => qso.utcInSeconds)
        .toList()
        .reversed
        .take(limit)
        .toList()
        .reversed
        .toList();
  }

  /// Releases the broadcast controllers and the timer.
  ///
  /// The manager lives as long as the provider container; disposing the
  /// container (app shutdown or a test tear-down) must not leave streams or
  /// periodic timers behind.
  void dispose() {
    contestTimer.stop();
    unawaited(_contestRunIdStreamController.close());
    unawaited(_isContestRunningStreamController.close());
    unawaited(_sessionPhaseStreamController.close());
    unawaited(_contestTypeStreamController.close());
    unawaited(_reviewStreamController.close());
  }
}

/// Outcome of one `startContest` call, consumed by the RUN button so a replay
/// that had to be abandoned is explained instead of silently replaced.
class RunStartResult {
  const new({
    required this.started,
    required this.source,
    this.abortedReason,
    this.replayContestName,
    this.notices = const [],
  });

  final bool started;
  final RunPlanSource source;
  final ReplayAbortReason? abortedReason;
  final String? replayContestName;
  final List<String> notices;
}
