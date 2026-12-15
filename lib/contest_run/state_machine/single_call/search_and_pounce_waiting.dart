part of 'search_and_pounce_run_state_machine.dart';

/// `SpWaitingHisExchange`: he answered with our call and his serial; the
/// operator copies the serial and Enter commits the QSO.
void _registerSpWaitingHisExchange(QsoStateBuilder builder) {
  builder.state(SpWaitingHisExchange, (definition) {
    _registerSpPassive(definition);
    _registerSpWaitingPlayback(definition);
    _registerSpWaitingSubmits(definition);
    definition.on(CmdWorkedBefore, (state, event) {
      // D3: F6 only plays its clip while waiting for his serial.
      return _spPlayOnly(definition, state, MyBefore());
    });
  });
}

/// Keys that replay what is on the air instead of submitting a copy.
void _registerSpWaitingPlayback(QsoEventDefinition definition) {
  definition
    ..on(CmdCancel, (state, event) {
      return _spCancelAndRearm(definition, state);
    })
    ..on(EvtRoundReplaced, (state, event) {
      return _spReplaceRound(definition, state, event);
    })
    ..on(CmdSendHisCall, (state, event) {
      return _spWaitingHisCall(definition, state, event);
    })
    ..on(CmdSendMyCall, (state, event) {
      return _spWaitingMyCall(definition, state);
    })
    ..on(CmdAgain, (state, event) {
      return _spWaitingAgain(definition, state);
    })
    ..on(CmdCq, (state, event) {
      return _spWaitingCq(definition, state);
    })
    ..on(CmdNoCopy, (state, event) => _spNoCopy(definition, state))
    ..on(EvtIdleTimeout, (state, event) {
      return _spWaitingIdleTimeout(definition, state);
    })
    ..on(EvtTxCompleted, (state, event) {
      return _spWaitingTxCompleted(definition, state, event);
    });
}

/// Enter, `;`, F2 and F3 all commit the QSO once both fields are copied.
void _registerSpWaitingSubmits(QsoEventDefinition definition) {
  definition
    ..on(CmdEnter, (state, event) {
      final cmd = event as CmdEnter;
      return _spSubmit(
        definition,
        state as SpWaitingHisExchange,
        cmd.input,
        cmd.myExchange,
      );
    })
    ..on(CmdSendCallAndMyExchange, (state, event) {
      final cmd = event as CmdSendCallAndMyExchange;
      return _spSubmit(
        definition,
        state as SpWaitingHisExchange,
        cmd.input,
        cmd.myExchange,
      );
    })
    ..on(CmdSendMyExchange, (state, event) {
      final cmd = event as CmdSendMyExchange;
      return _spSubmit(
        definition,
        state as SpWaitingHisExchange,
        cmd.input,
        cmd.myExchange,
      );
    })
    ..on(CmdSendTu, (state, event) {
      final cmd = event as CmdSendTu;
      if (cmd.input.hasCall && cmd.input.hasExchange) {
        return _spSubmit(
          definition,
          state as SpWaitingHisExchange,
          cmd.input,
          cmd.myExchange,
        );
      }
      return definition.transitionTo(state, [PlayMyAudio(spec: MyTu())]);
    });
}

QsoTransitionDefinition _spWaitingHisCall(
  QsoEventDefinition definition,
  SingleCallRunState state,
  QsoCommand event,
) {
  final input = (event as CmdSendHisCall).input;
  if (!input.hasCall) {
    return definition.transitionTo(state, [
      NotifyIgnoredShortcut(OperationEvent.hisCall),
    ]);
  }
  return definition.transitionTo(state, [
    PlayMyAudio(
      spec: MyHisCall(call: input.call),
      onComplete: EvtTxCompleted(kind: TxKind.hisCall, sentCall: input.call),
    ),
  ]);
}

QsoTransitionDefinition _spWaitingMyCall(
  QsoEventDefinition definition,
  SingleCallRunState state,
) {
  return definition.transitionTo(state, [
    PlayMyAudio(spec: MyCall()),
    _spReply(state as SpWaitingHisExchange),
  ]);
}

QsoTransitionDefinition _spWaitingAgain(
  QsoEventDefinition definition,
  SingleCallRunState state,
) {
  return definition.transitionTo(state, [
    PlayMyAudio(spec: MyAgn()),
    _spReply(state as SpWaitingHisExchange),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _spWaitingCq(
  QsoEventDefinition definition,
  SingleCallRunState state,
) {
  return definition.transitionTo(state, [
    PlayMyAudio(spec: MyCq()),
    _spReply(state as SpWaitingHisExchange),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _spWaitingIdleTimeout(
  QsoEventDefinition definition,
  SingleCallRunState state,
) {
  return definition.transitionTo(state, [
    _spReply(state as SpWaitingHisExchange, resetStream: true),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _spWaitingTxCompleted(
  QsoEventDefinition definition,
  SingleCallRunState state,
  QsoCommand event,
) {
  if ((event as EvtTxCompleted).kind != TxKind.hisCall) {
    return definition.transitionTo(state, const <QsoEffect>[]);
  }
  return definition.transitionTo(state, [
    _spReply(state as SpWaitingHisExchange, resetStream: true),
  ]);
}
