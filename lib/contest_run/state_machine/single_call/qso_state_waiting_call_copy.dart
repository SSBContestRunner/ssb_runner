import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_common.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_transitions.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_phase_waiting_call_copy.dart';

/// `WaitingCallCopy`: the operator is listening to the first call(s) of a
/// question and has not committed to a caller yet.
void registerWaitingCallCopy(QsoStateBuilder builder, int question) {
  builder.state(WaitingCallCopy, (definition) {
    final flow = WaitingCallCopyFlow(
      definition: definition,
      question: question,
    );
    registerQsoCommon(definition);
    _registerWaitingSubmits(definition, flow);
    _registerWaitingPlayback(definition);
    _registerWaitingCompletion(definition, flow);
  });
}

/// Enter / `;` route through the matcher; F5 replays or reports his callsign.
void _registerWaitingSubmits(
  QsoEventDefinition definition,
  WaitingCallCopyFlow flow,
) {
  definition
    ..on(CmdEnter, (state, event) {
      final command = event as CmdEnter;
      return flow.submit(
        state as WaitingCallCopy,
        QsoSubmit(
          input: command.input,
          myExchange: command.myExchange,
          action: 'enter',
          focusOnComplete: QsoFocusTarget.exchange,
        ),
      );
    })
    ..on(CmdSendCallAndMyExchange, (state, event) {
      final command = event as CmdSendCallAndMyExchange;
      return flow.submit(
        state as WaitingCallCopy,
        QsoSubmit(
          input: command.input,
          myExchange: command.myExchange,
          action: 'semicolon',
        ),
      );
    })
    ..on(CmdSendHisCall, (state, event) {
      return sendHisCallTransition(definition, state, event as CmdSendHisCall);
    })
    ..on(CmdSendMyExchange, (state, event) {
      return definition.transitionTo(state, [
        NotifyIgnoredShortcut(OperationEvent.exch),
      ]);
    });
}

/// Esc re-arms the listening timeout; AGN and the timeout replay every caller.
void _registerWaitingPlayback(QsoEventDefinition definition) {
  // Esc during F1 / F8 playback must cancel the pending skip, so the 10 s
  // listening timeout is re-armed here instead of staying cancelled.
  definition.on(CmdCancel, (state, event) {
    return definition.transitionTo(state, [
      StopAudio(),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ]);
  });
  definition.on(CmdAgain, (state, event) {
    // AGN restores every audible caller: a narrowed replay must not stay
    // narrowed behind a fresh ask.
    final restored = (state as WaitingCallCopy).withNarrowedCallsigns(null);
    return definition.transitionTo(restored, [
      PlayMyAudio(spec: MyAgn()),
      replayWaitingCallCopy(restored, resetStream: false),
    ]);
  });
  definition.on(EvtIdleTimeout, (state, event) {
    // Retry restores every audible caller: an ambiguous divergence must not
    // keep the round narrowed forever.
    final restored = restoreRound(state as WaitingCallCopy);
    return definition.transitionTo(restored, [
      replayWaitingCallCopy(restored),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ]);
  });
}

/// F5 completion feeds the transmitted callsign back into the matcher.
void _registerWaitingCompletion(
  QsoEventDefinition definition,
  WaitingCallCopyFlow flow,
) {
  definition.on(EvtTxCompleted, (state, event) {
    final sentCall = hisCallSent(event as EvtTxCompleted);
    if (sentCall == null) {
      return definition.transitionTo(state, const <QsoEffect>[]);
    }
    return flow.matchHisCall(state as WaitingCallCopy, sentCall);
  });
}
