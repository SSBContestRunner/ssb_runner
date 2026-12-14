import 'dart:async';

import 'package:flutter/services.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_state_change_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';
import 'package:ssb_runner/training/replay_answer_source.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Identity of one run: what to log under and how it was launched.
class ContestRunSpec {
  const new({
    required this.runId,
    required this.mode,
    required this.difficulty,
    required this.seed,
  });

  final String runId;
  final TrainingMode mode;
  final TrainingDifficulty difficulty;
  final int seed;
}

/// Collaborators the run drives.
class ContestEngineDeps {
  const new({
    required this.contestType,
    required this.contestTimer,
    required this.dataManager,
    required this.accentPolicy,
  });

  final ContestType contestType;
  final ContestTimer contestTimer;
  final ContestDataManager dataManager;
  final AccentPolicy accentPolicy;
}

/// Hooks the coordinator provides to observe the generated answers.
class ContestRunCallbacks {
  const new({
    this.answerSource,
    this.onAnswerGenerated,
    this.onAnswersExhausted,
  });

  final AnswerSource? answerSource;
  final void Function(ContestAnswer answer)? onAnswerGenerated;
  final void Function(String reason)? onAnswersExhausted;
}

class ContestRunningManager {
  new({
    required this.spec,
    required this.deps,
    required this.callbacks,
    required this.lifecycle,
  }) {
    deps.dataManager.audioLoader.setSessionRandom(_sessionRandom);
    lifecycle.attach(onPhase: _onLifecyclePhase, onKey: _onKeyEvent);
    _setupStateMachine();
    _setupKeyboardListener();
  }

  final ContestRunSpec spec;
  final ContestEngineDeps deps;
  final ContestRunCallbacks callbacks;
  final AppLifecyclePort lifecycle;

  String get runId => spec.runId;

  ContestType get _contestType => deps.contestType;

  ContestDataManager get _contestDataManager => deps.dataManager;

  ContestTimer get _contestTimer => deps.contestTimer;

  ScoreCalculator get _scoreCalculator => deps.contestType.scoreCalculator;

  TrainingMode get _mode => spec.mode;

  TrainingDifficulty get _difficulty => spec.difficulty;

  AnswerSource? get _answerSourceOverride => callbacks.answerSource;

  void Function(ContestAnswer answer)? get _onAnswerGenerated =>
      callbacks.onAnswerGenerated;

  void Function(String reason)? get _onAnswersExhausted =>
      callbacks.onAnswersExhausted;

  AccentPolicy get _accentPolicy => deps.accentPolicy;

  late final SessionRandom _sessionRandom = SessionRandom(spec.seed);

  /// Shared with [ContestStateChangeHandler] so the first question's accents
  /// are cached for playback, pre-synthesis and the QSO commit.
  late final AccentResolver _accentResolver = AccentResolver(
    policy: _accentPolicy,
    lookupDxccId: _contestDataManager.dxccManager.findCallsignDxccId,
  );

  late final ContestInputHandler _inputHandler =
      _contestDataManager.inputHandler;

  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;

  late final QsoStateMachine _stateMachine;

  final _stateStreamController =
      StreamController<SingleCallRunState>.broadcast();

  /// Current phase, for the UI hint and the "give up this round" entry.
  Stream<SingleCallRunState> get stateStream => _stateStreamController.stream;

  SingleCallRunState get currentState => _stateMachine.currentState;

  /// Difficulty this run was launched with. The UI uses it to decide how much
  /// guidance to show, so a later settings change cannot switch it mid-run.
  TrainingDifficulty get difficulty => _difficulty;

  late final ScoreManager scoreManager = ScoreManager(
    contestId: runId,
    stationCallsign: _contestDataManager.appSettings.stationCallsign,
    scoreCalculator: _scoreCalculator,
  );

  /// Question ordinal used by the `contest.match` diagnostics, starting at 1.
  int _questionIndex = 0;

  late final AnswerSource _answerGenerator = RecordingAnswerSource(
    _answerSourceOverride ??
        ContestAnswerGenerator(
          contestType: _contestType,
          callsignLoader: _contestDataManager.callsignLoader,
          mode: _mode,
          difficulty: _difficulty,
          random: _sessionRandom,
        ),
    (answer) {
      _questionIndex++;
      _onAnswerGenerated?.call(answer);
    },
  );

  /// Effects of the transition that ran last, so the coordinator can tell an
  /// ignored key (`NotifyIgnoredShortcut`) from a handled one.
  List<QsoEffect>? _lastEffects;

  List<QsoEffect>? _dispatchCommand(QsoCommand command) {
    _lastEffects = null;
    final nextState = _stateMachine.transition(command);
    if (nextState == null) {
      return null;
    }
    return _lastEffects;
  }

  late final ContestOperationEventHandler contestOperationEventHandler =
      ContestOperationEventHandler(
        runId: runId,
        dataManager: _contestDataManager,
        type: _contestType,
        input: _inputHandler,
        onDispatch: _dispatchCommand,
      );

  late final ContestStateChangeHandler _contestStateChangeHandler =
      ContestStateChangeHandler(
        runId: runId,
        timer: _contestTimer,
        type: _contestType,
        dataManager: _contestDataManager,
        scores: scoreManager,
        answerSource: _answerGenerator,
        answersExhausted: _onAnswersExhausted,
        accent: _accentPolicy,
        resolver: _accentResolver,
        dispatchCommand: (command) =>
            contestOperationEventHandler.dispatch(command),
      );

  bool _isPaused = false;

  late final _keyEventManager = KeyEventHandler(
    bindings: functionKeysFromSettings(_contestDataManager.appSettings),
    isPaused: () => _isPaused,
  );

  /// Operation events that were recognised but had nothing to do in the
  /// current phase. The console shows a short hint for them so a dead key
  /// press never looks like a broken keyboard or input method.
  final StreamController<OperationEvent> _ignoredShortcutController =
      StreamController<OperationEvent>.broadcast();

  Stream<OperationEvent> get ignoredShortcutStream =>
      _ignoredShortcutController.stream;

  bool _onKeyEvent(KeyEvent event) => _keyEventManager.onKeyEvent(event);

  void _setupStateMachine() {
    // First question starts a fresh phonic-lock and accent round.
    _contestDataManager.audioLoader.beginRound();
    final contestAnswer = _answerGenerator.generateAnswer();
    final answerAccents = _accentResolver.resolveAll(
      contestAnswer.pileupCallsigns,
    );

    void transitionListener(
      Transition<SingleCallRunState, QsoCommand, List<QsoEffect>> transition,
    ) {
      if (transition
          is! TransitionValid<
            SingleCallRunState,
            QsoCommand,
            List<QsoEffect>
          >) {
        return;
      }

      final toState = transition.to;
      _lastEffects = transition.sideEffect ?? const <QsoEffect>[];
      _stateStreamController.add(toState);
      unawaited(_contestStateChangeHandler.runEffects(_lastEffects!));
    }

    if (contestAnswer.isSearchAndPounce) {
      // S&P drives its own state machine: Enter pounces with our callsign, the
      // second Enter sends our exchange and commits, his TU closes the QSO.
      final initialState = SpListeningCq(
        currentCallAnswer: contestAnswer.callSign,
        currentExchangeAnswer: contestAnswer.exchange,
        accentDir: answerAccents[contestAnswer.callSign],
      );
      _stateMachine = initSearchAndPounceRunStateMachine(
        initialState: initialState,
        transitionListener: transitionListener,
      );
      _stateStreamController.add(initialState);
      unawaited(
        _contestStateChangeHandler.runEffects(initialEffectsFor(initialState)),
      );
      return;
    }

    final initialState = WaitingCallCopy(
      currentCallAnswer: contestAnswer.callSign,
      currentExchangeAnswer: contestAnswer.exchange,
      pileupCallsigns: contestAnswer.pileupCallsigns,
      pileupExchanges: contestAnswer.pileupExchanges,
      pileupAccents: answerAccents,
    );

    _stateMachine = initSingleCallRunStateMachine(
      initialState: initialState,
      transitionListener: transitionListener,
      questionIndex: () => _questionIndex,
    );

    _stateStreamController.add(initialState);
    unawaited(
      _contestStateChangeHandler.runEffects(initialEffectsFor(initialState)),
    );
  }

  void _setupKeyboardListener() {
    _keyEventManager.operationEventStream.listen((event) async {
      final handled = await contestOperationEventHandler.handleOperationEvent(
        event,
      );
      if (!handled && !_ignoredShortcutController.isClosed) {
        _ignoredShortcutController.add(event);
      }
    });

    _keyEventManager.inputAreaEventStream.listen((event) {
      _inputHandler.onSwitchCallsignAndExchange();
    });
  }

  /// A key released while the window is inactive never reaches this run, so
  /// the held-function-key latch is dropped instead of going stale.
  void _onLifecyclePhase(AppLifecyclePhase phase) {
    log.debug(
      'app lifecycle',
      tag: 'contest',
      fields: {'state': phase.name, 'paused': _isPaused},
    );
    if (phase != AppLifecyclePhase.resumed) {
      _keyEventManager.resetPressedKeys();
    }
  }

  /// Freezes this run: keyboard shortcuts are swallowed, the automatic
  /// follow-up timers stop, and audio keeps its position.
  void pause() {
    if (_isPaused) {
      return;
    }
    _isPaused = true;
    _contestStateChangeHandler.pause();
    contestOperationEventHandler.pause();
    _audioPlayer.pause();
  }

  /// Continues from the exact pause point. The keyboard gate is lifted before
  /// audio resumes so the queued segment can finish and advance normally.
  void resume() {
    if (!_isPaused) {
      return;
    }
    _isPaused = false;
    contestOperationEventHandler.resume();
    _audioPlayer.resume();
    _contestStateChangeHandler.resume();
  }

  void stop() {
    lifecycle.detach();
    unawaited(_ignoredShortcutController.close());
    _contestStateChangeHandler.dispose();
    contestOperationEventHandler.dispose();
    _contestDataManager.audioLoader.setSessionRandom(null);
    _stateMachine.dispose();
  }
}
