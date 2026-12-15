part of 'search_and_pounce_run_state_machine.dart';

/// `SpListeningCq`: hear "CQ &lt;his call&gt;"; Enter pounces with our callsign.
void _registerSpListening(QsoStateBuilder builder) {
  builder.state(SpListeningCq, (definition) {
    _registerSpPassive(definition);
    definition.on(
      CmdCancel,
      (state, event) => _spCancelAndRearm(definition, state),
    );
    definition.on(
      EvtRoundReplaced,
      (state, event) => _spReplaceRound(definition, state, event),
    );
    definition.on(CmdEnter, (state, event) {
      return _spListeningEnter(
        definition,
        state as SpListeningCq,
        event as CmdEnter,
      );
    });
    definition.on(CmdSendCallAndMyExchange, (state, event) {
      return _spListeningSemicolon(
        definition,
        state as SpListeningCq,
        event as CmdSendCallAndMyExchange,
      );
    });
    definition.on(CmdSendMyCall, (state, event) {
      return _spListeningMyCall(
        definition,
        state as SpListeningCq,
        event as CmdSendMyCall,
      );
    });
    definition.on(CmdAgain, (state, event) {
      return _spListeningAgain(definition, state as SpListeningCq);
    });
    definition.on(CmdCq, (state, event) {
      return _spListeningCq(definition, state as SpListeningCq);
    });
    definition.on(CmdNoCopy, (state, event) => _spNoCopy(definition, state));
    definition.on(EvtIdleTimeout, (state, event) {
      return _spListeningIdleTimeout(definition, state as SpListeningCq);
    });
    // D3: F3 / F6 only play their clip while listening.
    definition.on(CmdSendTu, (state, event) {
      return _spPlayOnly(definition, state, MyTu());
    });
    definition.on(CmdWorkedBefore, (state, event) {
      return _spPlayOnly(definition, state, MyBefore());
    });
  });
}

/// Esc during F8 playback cancels the pending skip and re-arms the listening
/// timeout so the same CQ keeps repeating.
QsoTransitionDefinition _spListeningEnter(
  QsoEventDefinition definition,
  SpListeningCq state,
  CmdEnter event,
) {
  if (!event.input.hasCall) {
    return definition.transitionTo(state, [_replaySpCq(state)]);
  }
  return _pounce(definition, state, autoFocusExchange: true);
}

QsoTransitionDefinition _spListeningSemicolon(
  QsoEventDefinition definition,
  SpListeningCq state,
  CmdSendCallAndMyExchange event,
) {
  if (!event.input.hasCall) {
    return definition.transitionTo(state, [_replaySpCq(state)]);
  }
  // D6: a manual `;` never steals focus from the operator.
  return _pounce(definition, state, autoFocusExchange: false);
}

/// D3: F4 with a copied callsign is equivalent to Enter, except that the manual
/// key keeps the caret where the operator left it (D6).
QsoTransitionDefinition _spListeningMyCall(
  QsoEventDefinition definition,
  SpListeningCq state,
  CmdSendMyCall event,
) {
  if (event.input.hasCall) {
    return _pounce(definition, state, autoFocusExchange: false);
  }
  return definition.transitionTo(state, [PlayMyAudio(spec: MyCall())]);
}

QsoTransitionDefinition _spListeningAgain(
  QsoEventDefinition definition,
  SpListeningCq state,
) {
  return definition.transitionTo(state, [
    PlayMyAudio(spec: MyAgn()),
    _replaySpCq(state),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _spListeningCq(
  QsoEventDefinition definition,
  SpListeningCq state,
) {
  return definition.transitionTo(state, [
    PlayMyAudio(spec: MyCq()),
    _replaySpCq(state),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _spListeningIdleTimeout(
  QsoEventDefinition definition,
  SpListeningCq state,
) {
  return definition.transitionTo(state, [
    _replaySpCq(state, resetStream: true),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _spPlayOnly(
  QsoEventDefinition definition,
  SingleCallRunState state,
  MyAudioSpec spec,
) => definition.transitionTo(state, [PlayMyAudio(spec: spec)]);
