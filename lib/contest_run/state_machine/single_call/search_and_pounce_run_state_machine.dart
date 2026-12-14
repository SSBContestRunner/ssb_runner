import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/logging/app_logger.dart';

part 'search_and_pounce_listening.dart';
part 'search_and_pounce_signoff.dart';
part 'search_and_pounce_waiting.dart';

/// Search & Pounce flow, separate from Run mode (see
/// single_call_run_state_machine.dart for the Run mode machine).
///
/// Two Enter presses drive a QSO, matching N1MM's ESM behaviour; the second one
/// commits the QSO and the rest of the exchange runs without further input:
///   SpListeningCq          Enter → pounce, send our callsign
///   SpWaitingHisExchange   Enter → send our exchange, log
///   SpSigningOff           auto  → next CQ after his TU
QsoStateMachine initSearchAndPounceRunStateMachine({
  required SpListeningCq initialState,
  required QsoTransitionListener transitionListener,
}) {
  return StateMachine.create((builder) {
    builder.initialState = initialState;
    _registerSpListening(builder);
    _registerSpWaitingHisExchange(builder);
    _registerSpSigningOff(builder);
    _registerSpTransitionLog(builder, transitionListener);
  });
}
