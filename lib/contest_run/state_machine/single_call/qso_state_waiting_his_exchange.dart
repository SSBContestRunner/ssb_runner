import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_common.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_transitions.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_phase_waiting_his_exchange.dart';

/// `WaitingHisExchange`: we sent the report; he is repeating his serial and the
/// operator copies it.
void registerWaitingHisExchange(QsoStateBuilder builder) {
  builder.state(WaitingHisExchange, (definition) {
    final flow = WaitingHisExchangeFlow(definition: definition);
    registerQsoCommon(definition);
    _registerExchangeSignOffs(definition, flow);
    _registerExchangeCopies(definition, flow);
    _registerExchangePlayback(definition);
    _registerExchangeCompletion(definition);
  });
}

/// Enter / `;` / F3 either sign off or correct the copied callsign.
void _registerExchangeSignOffs(
  QsoEventDefinition definition,
  WaitingHisExchangeFlow flow,
) {
  definition.on(CmdEnter, (state, event) {
    final command = event as CmdEnter;
    return flow.submit(
      state as WaitingHisExchange,
      QsoSubmit(
        input: command.input,
        myExchange: command.myExchange,
        action: 'enter',
        focusOnComplete: QsoFocusTarget.exchange,
      ),
      OperationEvent.submit,
    );
  });
  definition.on(CmdSendCallAndMyExchange, (state, event) {
    final stateVal = state as WaitingHisExchange;
    final command = event as CmdSendCallAndMyExchange;
    if (!command.input.hasCall) {
      return definition.transitionTo(stateVal, [
        replyEffects(stateVal, resetStream: true),
      ]);
    }
    return reportTransition(
      definition,
      CallerTarget(
        call: stateVal.currentCallAnswer,
        exchange: stateVal.currentExchangeAnswer,
        accentDir: stateVal.accentDir,
      ),
      MyReportDraft(
        submitCall: command.input.call,
        myExchange: command.myExchange,
        includeCall: true,
      ),
      stateVal,
    );
  });
}

/// F5 replays his callsign; F2 and F3 transmit our serial alone.
void _registerExchangeCopies(
  QsoEventDefinition definition,
  WaitingHisExchangeFlow flow,
) {
  definition.on(CmdSendHisCall, (state, event) {
    return sendHisCallTransition(definition, state, event as CmdSendHisCall);
  });
  definition.on(CmdSendMyExchange, (state, event) {
    final stateVal = state as WaitingHisExchange;
    return definition.transitionTo(stateVal, [
      PlayMyAudio(
        spec: MyExchangeOnly(
          myExchange: (event as CmdSendMyExchange).myExchange,
        ),
        onComplete: EvtTxCompleted(
          kind: TxKind.exchangeOnly,
          sentCall: stateVal.lastSentCall,
        ),
      ),
    ]);
  });
  definition.on(CmdSendTu, (state, event) {
    final stateVal = state as WaitingHisExchange;
    final command = event as CmdSendTu;
    if (!command.input.hasCall || !command.input.hasExchange) {
      return definition.transitionTo(stateVal, [PlayMyAudio(spec: MyTu())]);
    }
    return flow.submit(
      stateVal,
      QsoSubmit(
        input: command.input,
        myExchange: command.myExchange,
        action: 'tu',
      ),
      OperationEvent.tu,
    );
  });
}

/// AGN and the listening timeout repeat his exchange.
void _registerExchangePlayback(QsoEventDefinition definition) {
  definition.on(CmdAgain, (state, event) {
    final stateVal = state as WaitingHisExchange;
    return definition.transitionTo(stateVal, [
      PlayMyAudio(spec: MyAgn()),
      replyEffects(stateVal),
    ]);
  });
  definition.on(EvtIdleTimeout, (state, event) {
    return definition.transitionTo(state, [
      replyEffects(state as WaitingHisExchange, resetStream: true),
    ]);
  });
}

/// Completions of our exchange-only clip and of F5 both repeat his reply.
void _registerExchangeCompletion(QsoEventDefinition definition) {
  definition.on(EvtTxCompleted, (state, event) {
    final stateVal = state as WaitingHisExchange;
    final completed = event as EvtTxCompleted;
    return switch (completed.kind) {
      TxKind.hisCall => _hisCallCompleted(definition, stateVal, completed),
      TxKind.exchangeOnly => definition.transitionTo(stateVal, [
        replyEffects(stateVal, resetStream: true),
      ]),
      TxKind.report || TxKind.signingOff => definition.transitionTo(
        stateVal,
        const <QsoEffect>[],
      ),
    };
  });
}

QsoTransitionDefinition _hisCallCompleted(
  QsoEventDefinition definition,
  WaitingHisExchange state,
  EvtTxCompleted completed,
) {
  final sentCall = completed.sentCall;
  if (sentCall == null || sentCall.isEmpty) {
    return definition.transitionTo(state, const <QsoEffect>[]);
  }
  final updated = WaitingHisExchange(
    copied: state.copied,
    lastSentCall: sentCall,
    accentDir: state.accentDir,
  );
  return definition.transitionTo(updated, [
    replyEffects(updated, resetStream: true),
  ]);
}
