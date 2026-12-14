import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// Commands a phase does not act on. Registered first so every state has an
/// explicit handler and the log never reports a dropped command.
const _passiveCommandTypes = <Type>[
  CmdEnter,
  CmdSendCallAndMyExchange,
  CmdSendHisCall,
  CmdSendMyExchange,
  CmdAgain,
  CmdCq,
  CmdNoCopy,
  CmdCancel,
  CmdWipe,
  CmdSendTu,
  CmdSendMyCall,
  CmdWorkedBefore,
  EvtTxCompleted,
  EvtIdleTimeout,
];

/// Registers the handlers every Run / Pile-up phase shares.
void registerQsoCommon(QsoEventDefinition definition) {
  for (final type in _passiveCommandTypes) {
    definition.on(type, (state, event) {
      return definition.transitionTo(state, const <QsoEffect>[]);
    });
  }
  // Wipe never touches audio or the state, in any phase.
  definition.on(CmdWipe, (state, event) {
    return definition.transitionTo(state, [ClearInput()]);
  });
  // Esc stops the current transmission without moving the phase.
  definition.on(CmdCancel, (state, event) {
    return definition.transitionTo(state, [StopAudio()]);
  });
  // F3 / F4 / F6 are pure playback outside the transmitting phases.
  definition.on(CmdSendTu, (state, event) {
    return definition.transitionTo(state, [PlayMyAudio(spec: MyTu())]);
  });
  definition.on(CmdSendMyCall, (state, event) {
    return definition.transitionTo(state, [PlayMyAudio(spec: MyCall())]);
  });
  definition.on(CmdWorkedBefore, (state, event) {
    return definition.transitionTo(state, [PlayMyAudio(spec: MyBefore())]);
  });
  // A new question replaces the round in every phase, and F1 / F8 abandon it.
  // The sign-off phase overrides both abandon keys: a logged QSO is final.
  definition.on(EvtRoundReplaced, (state, event) {
    return _replaceQsoRound(definition, event as EvtRoundReplaced);
  });
  definition.on(CmdCq, (state, event) {
    return definition.transitionTo(
      state,
      abandonEffects(state, AbandonReason.cq),
    );
  });
  definition.on(CmdNoCopy, (state, event) {
    return definition.transitionTo(
      state,
      abandonEffects(state, AbandonReason.noCopy),
    );
  });
}

/// Rolls every phase into the replacement question.
QsoTransitionDefinition _replaceQsoRound(
  QsoEventDefinition definition,
  EvtRoundReplaced event,
) {
  final answer = event.nextAnswer;
  final next = WaitingCallCopy(
    copied: QsoPair(call: answer.callSign, exchange: answer.exchange),
    pileup: PileupRound(
      callsigns: answer.pileupCallsigns,
      exchanges: answer.pileupExchanges,
      accents: event.pileupAccents,
    ),
  );
  return definition.transitionTo(next, [
    replayWaitingCallCopy(next),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

/// Returns the callsign F5 actually transmitted, or `null` when this completion
/// belongs to another transmission or carried no callsign at all.
String? hisCallSent(EvtTxCompleted event) {
  if (event.kind != TxKind.hisCall) {
    return null;
  }
  final sentCall = event.sentCall;
  if (sentCall == null || sentCall.isEmpty) {
    return null;
  }
  return sentCall;
}
