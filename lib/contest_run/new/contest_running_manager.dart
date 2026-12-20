import 'dart:async';

import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_run_answers.dart';
import 'package:ssb_runner/contest_run/new/contest_run_keyboard.dart';
import 'package:ssb_runner/contest_run/new/contest_run_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_run_spec.dart';
import 'package:ssb_runner/contest_run/new/contest_state_change_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';

part 'contest_running_manager_extras.dart';

class ContestRunningManager {
  new({
    required this.spec,
    required this.deps,
    required this.callbacks,
    required this.lifecycle,
  }) {
    deps.dataManager.audioLoader.setSessionRandom(_answers.random);
    _keyboard = ContestRunKeyboard(
      ports: ContestKeyboardPorts(
        operations: contestOperationEventHandler,
        input: deps.dataManager.inputHandler,
        lifecycle: lifecycle,
        appSettings: deps.dataManager.appSettings,
      ),
      isPaused: () => _isPaused,
    )..attach();
    _setupStateMachine();
    _keyboard.listen();
  }

  final ContestRunSpec spec;
  final ContestEngineDeps deps;
  final ContestRunCallbacks callbacks;
  final AppLifecyclePort lifecycle;

  String get runId => spec.runId;

  /// Difficulty this run was launched with. The UI uses it to decide how much
  /// guidance to show, so a later settings change cannot switch it mid-run.
  ResolvedDifficulty get difficulty => spec.difficulty;

  late final ContestAnswers _answers = ContestAnswers(
    spec: spec,
    deps: deps,
    callbacks: callbacks,
  );

  late final ContestRunKeyboard _keyboard;

  late final ScoreManager scoreManager = _answers.scores;

  late final QsoStateMachine _stateMachine;

  final _stateStreamController =
      StreamController<SingleCallRunState>.broadcast();

  /// Current phase, for the UI hint and the "give up this round" entry.
  Stream<SingleCallRunState> get stateStream => _stateStreamController.stream;

  SingleCallRunState get currentState => _stateMachine.currentState;

  /// Operation events that had nothing to do in the current phase.
  Stream<OperationEvent> get ignoredShortcutStream =>
      _keyboard.ignoredShortcuts;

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
        context: ContestOperationContext(
          runId: runId,
          dataManager: deps.dataManager,
          contestType: deps.contestType,
          marks: callbacks.marks,
        ),
        input: deps.dataManager.inputHandler,
        onDispatch: _dispatchCommand,
      );

  late final ContestStateChangeHandler _contestStateChangeHandler =
      ContestStateChangeHandler(
        core: ContestHandlerCore(
          runId: runId,
          timer: deps.contestTimer,
          type: deps.contestType,
          dataManager: deps.dataManager,
        ),
        ports: ContestHandlerPorts(
          scores: scoreManager,
          answerSource: _answers.source,
          accents: _answers.accents,
          dispatch: (command) => contestOperationEventHandler.dispatch(command),
        ),
        options: ContestHandlerOptions(
          answersExhausted: callbacks.answers.onAnswersExhausted,
          pileup: (audioSeed: spec.audioSeed, difficulty: spec.difficulty),
        ),
      );

  bool _isPaused = false;

  void _setupStateMachine() {
    // First question starts a fresh phonic-lock and accent round.
    deps.dataManager.audioLoader.beginRound();
    final contestAnswer = _answers.source.generateAnswer();
    final answerAccents = _answers.accents.resolveAll(
      contestAnswer.pileupCallsigns,
    );

    final initialState = contestAnswer.isSearchAndPounce
        ? _startSearchAndPounce(contestAnswer, answerAccents)
        : _startRun(contestAnswer, answerAccents);

    _stateStreamController.add(initialState);
    unawaited(
      _contestStateChangeHandler.runEffects(initialEffectsFor(initialState)),
    );
  }

  /// S&P drives its own state machine: Enter pounces with our callsign, the
  /// second Enter sends our exchange and commits, his TU closes the QSO.
  SingleCallRunState _startSearchAndPounce(
    ContestAnswer contestAnswer,
    Map<String, String> answerAccents,
  ) {
    final initialState = SpListeningCq(
      copied: QsoPair(
        call: contestAnswer.callSign,
        exchange: contestAnswer.exchange,
      ),
      accentDir: answerAccents[contestAnswer.callSign],
    );
    _stateMachine = initSearchAndPounceRunStateMachine(
      initialState: initialState,
      transitionListener: _onTransition,
    );
    return initialState;
  }

  SingleCallRunState _startRun(
    ContestAnswer contestAnswer,
    Map<String, String> answerAccents,
  ) {
    final initialState = WaitingCallCopy(
      copied: QsoPair(
        call: contestAnswer.callSign,
        exchange: contestAnswer.exchange,
      ),
      pileup: PileupRound(
        callsigns: contestAnswer.pileupCallsigns,
        exchanges: contestAnswer.pileupExchanges,
        accents: answerAccents,
      ),
    );
    _stateMachine = initSingleCallRunStateMachine(
      initialState: initialState,
      transitionListener: _onTransition,
      questionIndex: () => _answers.questionIndex,
    );
    return initialState;
  }

  /// Publishes the new phase and runs the effects the transition implies.
  void _onTransition(
    Transition<SingleCallRunState, QsoCommand, List<QsoEffect>> transition,
  ) {
    if (transition
        is! TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      return;
    }
    final toState = transition.to;
    if (transition.event is EvtRoundReplaced) {
      callbacks.marks?.reset();
    }
    _lastEffects = transition.sideEffect ?? const <QsoEffect>[];
    _stateStreamController.add(toState);
    unawaited(_contestStateChangeHandler.runEffects(_lastEffects!));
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
    deps.dataManager.audioPlayer.pause();
  }

  /// Continues from the exact pause point. The keyboard gate is lifted before
  /// audio resumes so the queued segment can finish and advance normally.
  void resume() {
    if (!_isPaused) {
      return;
    }
    _isPaused = false;
    contestOperationEventHandler.resume();
    deps.dataManager.audioPlayer.resume();
    _contestStateChangeHandler.resume();
  }

  void stop() {
    _keyboard.dispose();
    _contestStateChangeHandler.dispose();
    contestOperationEventHandler.dispose();
    deps.dataManager.audioLoader.setSessionRandom(null);
    _stateMachine.dispose();
  }
}
