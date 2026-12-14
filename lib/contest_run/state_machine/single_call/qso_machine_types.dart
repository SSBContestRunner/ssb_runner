import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';

export 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
export 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
export 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
export 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';
export 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
export 'package:ssb_runner/state_machine/state_machine.dart';

/// One single-call QSO machine: current phase, accepted command and the effects
/// the accepted transition implies.
typedef QsoStateMachine =
    StateMachine<SingleCallRunState, QsoCommand, List<QsoEffect>>;

/// Builder handed to each per-state registration function.
typedef QsoStateBuilder =
    StateMachineBuilder<SingleCallRunState, QsoCommand, List<QsoEffect>>;

/// Observer the coordinator installs to follow every accepted transition.
typedef QsoTransitionListener =
    TransitionListener<SingleCallRunState, QsoCommand, List<QsoEffect>>;

/// Per-state registry of command handlers.
typedef QsoEventDefinition =
    EventTransitionDefinition<SingleCallRunState, QsoCommand, List<QsoEffect>>;

/// The next phase and its effects, as returned by a command handler.
typedef QsoTransitionDefinition =
    TransitionDefinition<SingleCallRunState, List<QsoEffect>>;

/// The caller one decision applies to, with its exchange and locked voice.
class CallerTarget {
  const new({required this.call, required this.exchange, this.accentDir});

  final String call;
  final String exchange;
  final String? accentDir;
}

/// One operator submission: the copied fields, our serial, the shortcut that
/// produced it and where the caret should go once our transmission finished.
class QsoSubmit {
  const new({
    required this.input,
    required this.myExchange,
    required this.action,
    this.focusOnComplete,
  });

  final InputSnapshot input;
  final String myExchange;

  /// Shortcut name used by the `contest.match` diagnostics (`enter`, `f2`, …).
  final String action;
  final QsoFocusTarget? focusOnComplete;
}
