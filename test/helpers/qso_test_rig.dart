import 'dart:async';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_running_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_state_change_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// One manually-fired timer used by the replay-deadline tests.
class QsoTestManualTimer implements Timer {
  new(this.remaining, this._callback);

  Duration remaining;
  final void Function() _callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() {
    _active = false;
  }

  void fire() {
    if (!_active) {
      return;
    }
    _active = false;
    _callback();
  }
}

/// Drives delayed replay timers by hand so the 500 ms boundary is exact.
class QsoTestManualTimerScheduler {
  final List<QsoTestManualTimer> _timers = <QsoTestManualTimer>[];

  int get activeTimers => _timers.where((timer) => timer.isActive).length;
  int get createdTimers => _timers.length;

  Timer create(Duration delay, void Function() callback) {
    final timer = QsoTestManualTimer(delay, callback);
    _timers.add(timer);
    return timer;
  }

  void advance(Duration duration) {
    for (final timer in List<QsoTestManualTimer>.of(_timers)) {
      if (!timer.isActive) {
        continue;
      }
      if (timer.remaining > duration) {
        timer.remaining -= duration;
      } else {
        timer.fire();
      }
    }
  }
}

class QsoTestAudioSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  Stream<void> get finished => _finished.stream;

  @override
  bool get hasVoice => true;

  @override
  void start() {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }
}

class QsoTestAudioEngine implements AudioEngine {
  final List<QsoTestAudioSegment> segments = <QsoTestAudioSegment>[];

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final segment = QsoTestAudioSegment();
    segments.add(segment);
    return segment;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => false;

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      false;

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused(bool paused) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}

/// Records and synthesises every clip used by the cross-layer replay tests.
class QsoTestPileupLoader extends AudioLoader {
  new({this.gateOwnCall, this.gateGroupLoad});

  final Completer<void>? gateOwnCall;
  final Completer<void>? gateGroupLoad;
  bool failOwnCall = false;
  bool emptyOwnCall = false;
  bool failGroupPieces = false;

  int pieces = 0;
  final List<String> ownCalls = <String>[];
  final List<String> pieceCalls = <String>[];
  final List<String> pieceAccents = <String>[];
  bool _ownCallGateUsed = false;

  void releaseOwnCall() {
    final gate = gateOwnCall;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  void releaseGroupLoad() {
    final gate = gateGroupLoad;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    if (audioPayload is CallsignPayload) {
      ownCalls.add(audioPayload.callsign);
      if (!_ownCallGateUsed && gateOwnCall != null) {
        _ownCallGateUsed = true;
        await gateOwnCall!.future;
      }
      if (failOwnCall) {
        throw StateError('own call load failed');
      }
      if (emptyOwnCall) {
        return Uint8List(0);
      }
    }
    return Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]);
  }

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    pieces++;
    pieceCalls.add(callsignPayload.callsign);
    pieceAccents.add(accentDir);
    if (gateGroupLoad != null && !gateGroupLoad!.isCompleted) {
      await gateGroupLoad!.future;
    }
    if (failGroupPieces) {
      throw StateError('pile-up piece load failed');
    }
    return List<Uint8List>.generate(
      callsignPayload.callsign.length,
      (_) => Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]),
    );
  }
}

class QsoTestRecordedTransition {
  new(this.event, this.to, this.effects);

  final QsoCommand event;
  final SingleCallRunState to;
  final List<QsoEffect> effects;
}

class QsoTestAnswerSource implements AnswerSource {
  new(this._answers);

  final List<ContestAnswer> _answers;

  int calls = 0;
  String? lastRequeueCallsign;
  String? lastWorkedCallsign;
  bool lastReplacePileup = false;

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) {
    lastRequeueCallsign = requeueCallsign;
    lastWorkedCallsign = workedCallsign;
    lastReplacePileup = replacePileup;
    final answer =
        _answers[calls < _answers.length ? calls : _answers.length - 1];
    calls++;
    return answer;
  }
}

class QsoTestContestType implements ContestType {
  final _exchange = QsoTestExchangeManager();

  @override
  RegExp get allowExchangeRegex => RegExp('[A-Za-z0-9/]');

  @override
  ExchangeManager get exchangeManager => _exchange;

  @override
  ScoreCalculator get scoreCalculator => QsoTestScoreCalculator();

  @override
  String buildMyExchange(int qsoNumber) => qsoNumber.toString();

  @override
  String formatExchangeForAudio(String exchange) => exchange;
}

class QsoTestExchangeManager implements ExchangeManager {
  @override
  String generateExchange(
    SessionRandom random, {
    required String callerCallsign,
  }) => random.nextExchange(3000).toString();

  @override
  String processExchange(String exchange) => exchange;
}

class QsoTestScoreCalculator implements ScoreCalculator {
  @override
  String get stationCallsign => 'A1AAA';

  @override
  CorrectnessType calculateCorrectness(QsoTableData submitQso) => Correct();

  @override
  ScoreData calculateScore(List<QsoTableData> qsos) => ScoreData.initial();
}

/// A real state machine, effect runner and operation handler with controllable
/// audio, ready to be mounted under a fake contest manager and console.
class QsoTestRig {
  new({
    required this.dataManager,
    required this.database,
    required this.input,
    required this.answers,
    required this.machine,
    required this.handler,
    required this.operationHandler,
    required this.transitions,
    required this.audioPlayer,
    required this.scoreManager,
    required this.stateStream,
    required this.ignoredShortcutStream,
    required this.ignoredListeners,
    required this.closeStreams,
  });

  final AppDatabase database;
  final ContestDataManager dataManager;
  final ContestInputHandler input;
  final AnswerSource answers;
  final QsoStateMachine machine;
  final ContestStateChangeHandler handler;
  final ContestOperationEventHandler operationHandler;
  final List<QsoTestRecordedTransition> transitions;
  final AudioPlayer audioPlayer;
  final ScoreManager scoreManager;
  final Stream<SingleCallRunState> stateStream;
  final Stream<OperationEvent> ignoredShortcutStream;
  final List<void Function(OperationEvent)> ignoredListeners;
  final Future<void> Function() closeStreams;

  void addIgnoredShortcut(OperationEvent event) {
    for (final listener in ignoredListeners) {
      listener(event);
    }
  }

  bool _disposed = false;

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    audioPlayer.stopPlay();
    handler.dispose();
    operationHandler.dispose();
    unawaited(closeStreams());
    unawaited(database.close().catchError((_) {}));
  }
}

/// Creates the real state-machine stack with a real [ContestInputHandler].
Future<QsoTestRig> createQsoTestRig({
  required SingleCallRunState initialState,
  AudioLoader? audioLoader,
  AudioPlayer? audioPlayer,
  Duration? retryTimeout,
  Timer Function(Duration delay, void Function() callback)?
  delayedReplayTimerFactory,
  AnswerSource? answerSource,
  CallsignLoader? callsignLoader,
  bool searchAndPounce = false,
  int audioSeed = 42,
  TrainingDifficulty difficulty = TrainingDifficulty.standard,
}) async {
  final db = AppDatabase(NativeDatabase.memory());
  final input = ContestInputHandler();
  final settings = AppSettings(
    prefs: await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    ),
  )..stationCallsign = 'A1AAA';

  final transitions = <QsoTestRecordedTransition>[];
  final stateController = StreamController<SingleCallRunState>.broadcast();
  final ignoredController = StreamController<OperationEvent>.broadcast();
  final ignoredListeners = <void Function(OperationEvent)>[
    (event) {
      if (!ignoredController.isClosed) {
        ignoredController.add(event);
      }
    },
  ];
  late ContestStateChangeHandler handler;
  late ContestOperationEventHandler operationHandler;
  late QsoStateMachine machine;

  void listener(Transition<SingleCallRunState, QsoCommand, List<QsoEffect>> t) {
    if (t is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      transitions.add(
        QsoTestRecordedTransition(t.event, t.to, t.sideEffect ?? const []),
      );
      if (!stateController.isClosed) {
        stateController.add(t.to);
      }
      unawaited(handler.runEffects(t.sideEffect ?? const <QsoEffect>[]));
    }
  }

  final contestType = QsoTestContestType();
  final answers = QsoTestAnswerSource(<ContestAnswer>[
    ContestAnswer(
      callSign: 'B100IARU',
      exchange: '59 001',
      pileupCallsigns: const ['B100IARU'],
      mode: TrainingMode.pileup,
    ),
    ContestAnswer(
      callSign: 'C3CCC',
      exchange: '59 002',
      pileupCallsigns: const ['C3CCC'],
      mode: TrainingMode.pileup,
    ),
  ]);
  final player = audioPlayer ?? AudioPlayer(engine: QsoTestAudioEngine());
  final dataManager = ContestDataManager(
    audioLoader: audioLoader ?? QsoTestPileupLoader(),
    audioPlayer: player,
    appSettings: settings,
    appDatabase: db,
    callsignLoader: callsignLoader ?? CallsignLoader(),
    dxccManager: DxccManager(database: db),
    inputHandler: input,
  );
  final timer = ContestTimer(onContestEnd: () {});
  final scoreManager = ScoreManager(
    contestId: 'run-1',
    stationCallsign: 'A1AAA',
    scoreCalculator: QsoTestScoreCalculator(),
  );

  machine = searchAndPounce
      ? initSearchAndPounceRunStateMachine(
          initialState: SpListeningCq(
            currentCallAnswer: initialState is SpListeningCq
                ? initialState.currentCallAnswer
                : 'A1AAA',
            currentExchangeAnswer: initialState is SpListeningCq
                ? initialState.currentExchangeAnswer
                : '007',
            accentDir: initialState is SpListeningCq
                ? initialState.accentDir
                : null,
          ),
          transitionListener: listener,
        )
      : initSingleCallRunStateMachine(
          initialState: initialState,
          transitionListener: listener,
        );

  handler = ContestStateChangeHandler(
    contestRunId: 'run-1',
    contestTimer: timer,
    contestType: contestType,
    contestDataManager: dataManager,
    scoreManager: scoreManager,
    audioSeed: audioSeed,
    difficulty: difficulty,
    contestAnswerGenerator: answerSource ?? answers,
    accentPolicy: const AccentPolicy(IncomingAccent.auto),
    dispatch: (command) => operationHandler.dispatch(command),
    retryTimeout: retryTimeout ?? const Duration(seconds: 10),
    delayedReplayTimerFactory: delayedReplayTimerFactory,
  );

  operationHandler = ContestOperationEventHandler(
    contestRunId: 'run-1',
    contestDataManager: dataManager,
    contestType: contestType,
    inputHandler: input,
    dispatchCommand: (command) =>
        machine.transition(command) == null ? null : transitions.last.effects,
  );

  return QsoTestRig(
    dataManager: dataManager,
    database: db,
    input: input,
    answers: answers,
    machine: machine,
    handler: handler,
    operationHandler: operationHandler,
    transitions: transitions,
    audioPlayer: player,
    scoreManager: scoreManager,
    stateStream: stateController.stream,
    ignoredShortcutStream: ignoredController.stream,
    ignoredListeners: ignoredListeners,
    closeStreams: () async {
      await stateController.close();
      await ignoredController.close();
    },
  );
}

/// Adapts a [QsoTestRig] to the [ContestRunningManager] surface the console
/// subscribes to. It never registers a global keyboard listener itself.
class QsoTestRunningManager
    with WidgetsBindingObserver
    implements ContestRunningManager {
  new({required this.rig, this.difficulty = TrainingDifficulty.beginner});

  final QsoTestRig rig;

  @override
  final TrainingDifficulty difficulty;

  @override
  String get runId => 'test-run';

  @override
  SingleCallRunState get currentState => rig.machine.currentState;

  @override
  Stream<SingleCallRunState> get stateStream => rig.stateStream;

  @override
  Stream<OperationEvent> get ignoredShortcutStream => rig.ignoredShortcutStream;

  @override
  ContestOperationEventHandler get contestOperationEventHandler =>
      rig.operationHandler;

  @override
  ScoreManager get scoreManager => rig.scoreManager;

  @override
  void pause() {
    rig.handler.pause();
    rig.operationHandler.pause();
    rig.audioPlayer.pause();
  }

  @override
  void resume() {
    rig.operationHandler.resume();
    rig.audioPlayer.resume();
    rig.handler.resume();
  }

  @override
  void stop() {
    rig.handler.dispose();
    rig.operationHandler.dispose();
  }
}
