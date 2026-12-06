import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';
import 'package:ssb_runner/training/replay_answer_source.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

class ContestRunningManager with WidgetsBindingObserver {
  final String runId;
  final ContestType _contestType;
  final ContestDataManager _contestDataManager;
  final ContestTimer _contestTimer;
  final ScoreCalculator _scoreCalculator;
  final TrainingMode _mode;
  final TrainingDifficulty _difficulty;
  final AnswerSource? _answerSourceOverride;
  final void Function(ContestAnswer answer)? _onAnswerGenerated;
  final void Function(String reason)? _onAnswersExhausted;
  final AccentPolicy _accentPolicy;
  late final SessionRandom _sessionRandom = SessionRandom(_seed);
  final int _seed;

  late final ContestInputHandler _inputHandler =
      _contestDataManager.inputHandler;

  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;

  late final StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
  _stateMachine;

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

  late final AnswerSource _answerGenerator = RecordingAnswerSource(
    _answerSourceOverride ??
        ContestAnswerGenerator(
          contestType: _contestType,
          callsignLoader: _contestDataManager.callsignLoader,
          mode: _mode,
          difficulty: _difficulty,
          random: _sessionRandom,
        ),
    _onAnswerGenerated,
  );

  late final ContestStateChangeHandler _contestStateChangeHandler =
      ContestStateChangeHandler(
        contestRunId: runId,
        contestTimer: _contestTimer,
        contestType: _contestType,
        contestDataManager: _contestDataManager,
        stateMachine: _stateMachine,
        scoreManager: scoreManager,
        contestAnswerGenerator: _answerGenerator,
        onAnswersExhausted: _onAnswersExhausted,
        accentPolicy: _accentPolicy,
      );

  late final ContestOperationEventHandler contestOperationEventHandler =
      ContestOperationEventHandler(
        contestRunId: runId,
        contestDataManager: _contestDataManager,
        contestType: _contestType,
        stateMachine: _stateMachine,
        inputHandler: _inputHandler,
        onAbandonRound: (reason) =>
            _contestStateChangeHandler.abandonRound(reason: reason),
        onCancelPendingAbandon:
            _contestStateChangeHandler.invalidatePendingAbandon,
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

  late final KeyEventCallback _keyEventCallback = _onKeyEvent;

  bool _onKeyEvent(KeyEvent event) => _keyEventManager.onKeyEvent(event);

  ContestRunningManager({
    required this.runId,
    required this._contestTimer,
    required this._contestType,
    required this._contestDataManager,
    required this._scoreCalculator,
    required this._mode,
    required this._difficulty,
    required this._seed,
    AnswerSource? answerSource,
    required this._accentPolicy,
    this._onAnswerGenerated,
    this._onAnswersExhausted,
  }) : _answerSourceOverride = answerSource {
    _contestDataManager.audioLoader.setSessionRandom(_sessionRandom);
    WidgetsBinding.instance.addObserver(this);
    _setupStateMachine();
    _setupKeyboardListener();
  }

  void _setupStateMachine() {
    // First question starts a fresh phonic-lock round.
    _contestDataManager.audioLoader.beginRound();
    final contestAnswer = _answerGenerator.generateAnswer();

    void transitionListener(
      Transition<SingleCallRunState, SingleCallRunEvent, Null> transition,
    ) {
      if (transition
          is! TransitionValid<SingleCallRunState, SingleCallRunEvent, Null>) {
        return;
      }

      final toState = transition.to;
      _stateStreamController.add(toState);
      _contestStateChangeHandler.handleToState(
        toState,
        event: transition.event,
      );

      if (transition.event is AbandonQso || transition.event is NoCopy) {
        // F1 / F8 abandon a round without clearing the text fields, so reset
        // the auto-focus latch so the next round still jumps to exchange.
        _inputHandler.isRstFilled = false;
      }

      if (toState is WaitingSubmitMyExchange &&
          toState.isOperateInput &&
          !_inputHandler.isRstFilled) {
        _inputHandler.onRstFilled(true);
      } else if (toState is SpWaitingHisExchange &&
          !_inputHandler.isRstFilled) {
        // S&P copies the runner's serial into the exchange field, so prefill
        // the report and move focus there to start copying.
        _inputHandler.onRstFilled(true);
      }
    }

    if (contestAnswer.isSearchAndPounce) {
      // S&P drives its own state machine: Enter pounces with our callsign, the
      // second Enter sends our exchange and commits, his TU closes the QSO.
      final initialState = SpListeningCq(
        currentCallAnswer: contestAnswer.callSign,
        currentExchangeAnswer: contestAnswer.exchange,
      );
      _stateMachine = initSearchAndPounceRunStateMachine(
        initialState: initialState,
        transitionListener: transitionListener,
      );
      _stateStreamController.add(initialState);
      _contestStateChangeHandler.handleToState(initialState);
      return;
    }

    final initialState = WaitingSubmitCall(
      currentCallAnswer: contestAnswer.callSign,
      currentExchangeAnswer: contestAnswer.exchange,
      pileupCallsigns: contestAnswer.pileupCallsigns,
      pileupExchanges: contestAnswer.pileupExchanges,
      pileupAccents: resolvePileupAccentMap(
        contestAnswer.pileupCallsigns,
        accentPolicy: _accentPolicy,
        dxccManager: _contestDataManager.dxccManager,
      ),
    );

    _stateMachine = initSingleCallRunStateMachine(
      initialState: initialState,
      transitionListener: transitionListener,
    );

    _stateStreamController.add(initialState);
    _contestStateChangeHandler.handleToState(initialState);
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
      // Space toggles focus manually without setting the auto-focus latch;
      // setting `isRstFilled` here used to suppress the later Enter -> exchange
      // focus jump whenever the operator pressed Space while copying a call.
      _inputHandler.onSwitchCallsignAndExchange();
    });

    ServicesBinding.instance.keyboard.addHandler(_keyEventCallback);
  }

  /// A key released while the window is inactive never reaches this run, so
  /// the held-function-key latch is dropped instead of going stale.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    log.debug(
      'app lifecycle',
      tag: 'contest',
      fields: {'state': state.name, 'paused': _isPaused},
    );
    if (state != AppLifecycleState.resumed) {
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
    WidgetsBinding.instance.removeObserver(this);
    _ignoredShortcutController.close();
    _contestStateChangeHandler.dispose();
    contestOperationEventHandler.dispose();
    _contestDataManager.audioLoader.setSessionRandom(null);
    _stateMachine.dispose();
    ServicesBinding.instance.keyboard.removeHandler(_keyEventCallback);
  }
}
