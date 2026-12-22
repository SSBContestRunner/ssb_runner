import 'dart:async';

import 'package:ssb_runner/contest_run/new/contest_manager_deps.dart';
import 'package:ssb_runner/contest_run/new/contest_run_service_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_run_start_models.dart';
import 'package:ssb_runner/contest_run/new/contest_run_start_result.dart';
import 'package:ssb_runner/contest_run/new/contest_run_starter.dart';
import 'package:ssb_runner/contest_run/new/contest_run_value_types.dart';
import 'package:ssb_runner/contest_run/new/contest_station_exchange.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';

export 'package:ssb_runner/contest_run/new/contest_run_start_result.dart';

part 'contest_manager_update.dart';

/// Lifecycle of a timed run. [resuming] is the 3-2-1 window before a paused
/// run continues; audio and the clock stay frozen until it completes.
enum ContestSessionPhase { idle, running, paused, resuming, settling }

/// Owns the session lifecycle and the public state the UI reads.
///
/// Everything that happens *inside* a run belongs to the running manager; this
/// coordinator only starts, freezes and ends it, and keeps the persisted
/// records and the review.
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

  late final AppDatabase _appDatabase = _contestDataManager.appDatabase;

  /// Shared database used by the history backup and restore entry.
  AppDatabase get database => _appDatabase;

  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;

  AudioLoader get audioLoader => _contestDataManager.audioLoader;
  AudioPlayer get audioPlayer => _audioPlayer;
  AppSettings get appSettings => _contestDataManager.appSettings;

  late final ContestRunRecords _records = ContestRunRecords(_appDatabase);
  late final ContestStationExchange _exchange = ContestStationExchange(
    settings: appSettings,
    dxccManager: _contestDataManager.dxccManager,
  );

  final _reviewStreamController =
      StreamController<TrainingRunReview>.broadcast();
  Stream<TrainingRunReview> get reviewStream => _reviewStreamController.stream;

  late final ContestRunReviewWriter _reviews = ContestRunReviewWriter(
    database: _appDatabase,
    settings: appSettings,
    timer: contestTimer,
    reviews: _reviewStreamController,
  );

  final ContestQuestionMarks _questionMarks = ContestQuestionMarks();
  final _settlementFailureController = StreamController<String>.broadcast();
  Future<bool>? _pendingCompletion;

  /// Failures of the asynchronous settlement save; UI shows a notice.
  Stream<String> get settlementFailureStream =>
      _settlementFailureController.stream;

  /// In-memory star state of the current question.
  ContestQuestionMarks get questionMarks => _questionMarks;

  bool get canToggleQuestionMark =>
      _isContestRunning &&
      _sessionPhase == ContestSessionPhase.running &&
      (contestRunningManager?.acceptsDraftMark ?? false);

  void toggleQuestionMark() {
    if (!canToggleQuestionMark) return;
    _questionMarks.toggle();
  }

  late final ContestRunStarter _starter = ContestRunStarter(
    engine: ContestRunStartEngine(
      settings: appSettings,
      dataManager: _contestDataManager,
      contestTimer: contestTimer,
    ),
    records: _records,
    callbacks: ContestRunCallbacks(
      answers: ContestRunAnswerCallbacks(
        onAnswerGenerated: _recordAnswer,
        onAnswersExhausted: _stopOnAnswersExhausted,
      ),
      marks: _questionMarks,
    ),
    hooks: ContestRunStartHooks(
      reset: () {
        _contestDataManager.inputHandler.clear();
        _eventLog.clear();
      },
      adoptRun: _adoptRun,
      bindRun: _bindRun,
      onHeaderPersisted: _onHeaderPersisted,
    ),
  );

  String _currentContestRunId = '';
  final _contestRunIdStreamController = StreamController<String>.broadcast();

  Stream<String> get contestRunIdStream => _contestRunIdStreamController.stream;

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

  final _contestTypeStreamController =
      StreamController<ContestType>.broadcast();

  Stream<ContestType> get contestTypeStream =>
      _contestTypeStreamController.stream;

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

  Future<RunStartResult> startContest() => _starter.start();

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

  void _stopOnAnswersExhausted(String reason) => stopContest(reason: reason);

  void stopContest({String reason = 'stopped'}) {
    if (!_isContestRunning || _pendingCompletion != null) {
      return;
    }

    final run = _activeRun;
    final contestType = _activeContestType;
    final runningManager = contestRunningManager;
    final endedAt = DateTime.now().toUtc();
    // Clear the live snapshot before any end-of-run event reaches listeners,
    // so every subscriber reads `activeRun == null` on the very same frame the
    // session leaves the running state and falls back to ordinary settings.
    _activeRun = null;
    _logStopped(run, reason);
    _leaveRunningState(runningManager);
    if (run == null || contestType == null) {
      _finishSettlement();
      return;
    }
    _startSettlement(run, contestType, reason, (
      events: List<TrainingRunEvent>.of(_eventLog),
      endedAt: endedAt,
      runningManager: runningManager,
    ));
  }

  /// Stops a live run (normal stop path) and waits for every pending save.
  ///
  /// Returns false on timeout or any failed write so callers can restore the
  /// ready state instead of terminating the app.
  Future<bool> stopForUpdateInstall({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (_isContestRunning) {
      stopContest(reason: 'update_install');
    }
    final pending = _pendingCompletion;
    if (pending == null) {
      return true;
    }
    try {
      return await pending.timeout(timeout);
    } on TimeoutException {
      return false;
    } on Object {
      return false;
    }
  }

  /// The operator's own exchange for the 1-based [qsoNumber].
  ///
  /// While a session runs it uses the contest type frozen at start (identical
  /// to what is actually transmitted); on standby it previews the next session
  /// from the current contest, callsign and station settings.

  String myExchangeFor(int qsoNumber) => _exchange.myExchangeFor(
    qsoNumber,
    live: _isContestRunning ? _activeContestType : null,
  );

  Future<int> countCurrentRunQso() => _records.countQso(_currentContestRunId);

  Future<List<int>> recentCurrentRunQsoTimes({int limit = 6}) =>
      _records.recentQsoTimes(_currentContestRunId, limit: limit);

  /// Releases the broadcast controllers and the timer.
  ///
  /// The manager lives as long as the provider container; disposing the
  /// container (app shutdown or a test tear-down) must not leave streams or
  /// periodic timers behind.
  void dispose() {
    contestTimer.stop();
    audioLoader.cancelWarmUp();
    cancelStandbyNoiseBedPrewarm();
    _questionMarks.dispose();
    unawaited(_contestRunIdStreamController.close());
    unawaited(_isContestRunningStreamController.close());
    unawaited(_sessionPhaseStreamController.close());
    unawaited(_contestTypeStreamController.close());
    unawaited(_reviewStreamController.close());
    unawaited(_settlementFailureController.close());
  }
}
