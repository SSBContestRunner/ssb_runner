import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_transition_log.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_state_he_asking.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_state_he_repeating.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_state_reporting.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_state_signing_off.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_state_waiting_call_copy.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_state_waiting_his_exchange.dart';

export 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
export 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// Exhaustive, side-effect producing Run / Pile-up state machine.
///
/// Every accepted command yields the next state *and* the complete list of
/// effects it implies, so audio, focus, timers and logging all follow from the
/// transition instead of being guessed in two different layers.
///
/// Each phase lives in its own registration library; this entry point only
/// wires them together and logs the accepted transitions.
QsoStateMachine initSingleCallRunStateMachine({
  required SingleCallRunState initialState,
  required QsoTransitionListener transitionListener,
  int Function()? questionIndex,
}) {
  int question() => questionIndex?.call() ?? 0;
  return StateMachine.create((builder) {
    builder.initialState = initialState;
    registerWaitingCallCopy(builder, question());
    registerHeRepeatingCall(builder, question());
    registerHeAskingMyExchange(builder, question());
    registerSendingMyReport(builder);
    registerWaitingHisExchange(builder);
    registerSigningOff(builder);
    registerQsoTransitionLog(builder, transitionListener);
  });
}
