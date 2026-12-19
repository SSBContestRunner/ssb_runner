part of 'search_and_pounce_run_state_machine.dart';

/// `SpSigningOff`: the QSO is already logged; only Esc may stop the audio.
void _registerSpSigningOff(QsoStateBuilder builder) {
  builder.state(SpSigningOff, (definition) {
    _registerSpPassive(definition);
    definition.on(EvtRoundReplaced, (state, event) {
      return _spReplaceRound(definition, state, event);
    });
    definition.on(CmdWipe, (state, event) {
      return _spClearInput(definition, state);
    });
  });
}

/// Registers the shared log listener that reports every transition.
///
/// Every S&P phase registers the shared passive no-ops for all commands, and the
/// machine can only start in [SpListeningCq], so this listener never sees a
/// dropped command: the Run machine's logger owns that diagnostic.
void _registerSpTransitionLog(
  QsoStateBuilder builder,
  QsoTransitionListener transitionListener,
) {
  builder.onTransition((transition) {
    if (transition
        is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      _logSpTransition(transition);
    }
    transitionListener(transition);
  });
}

void _logSpTransition(
  TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>> transition,
) {
  log.info(
    'onTransition: from=${transition.from.runtimeType} '
    'to=${transition.to.runtimeType} '
    'event=${transition.event.runtimeType}',
    tag: 'contest.state',
    fields: {
      'call': switch (transition.to) {
        SpListeningCq s => s.currentCallAnswer,
        SpWaitingHisExchange s => s.currentCallAnswer,
        SpSigningOff s => s.currentCallAnswer,
        _ => null,
      },
      'effects': [
        for (final effect in transition.sideEffect ?? const <QsoEffect>[])
          effect.runtimeType.toString(),
      ],
    },
  );
}

const _spPassiveCommandTypes = <Type>[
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

/// Registers an explicit no-op for every command a phase does not use, so the
/// S&P log never reports a dropped event.
void _registerSpPassive(QsoEventDefinition definition) {
  for (final type in _spPassiveCommandTypes) {
    definition.on(type, (state, event) {
      return definition.transitionTo(state, const <QsoEffect>[]);
    });
  }
  definition.on(CmdWipe, (state, event) {
    return definition.transitionTo(state, [ClearInput()]);
  });
  definition.on(CmdCancel, (state, event) {
    return definition.transitionTo(state, [StopAudio()]);
  });
  // F3 / F4 / F6 are opt-in per phase: the sign-off phase must ignore them so
  // the already logged QSO's audio is never truncated (D3).
}

QsoTransitionDefinition _spClearInput(
  QsoEventDefinition definition,
  SingleCallRunState state,
) => definition.transitionTo(state, [ClearInput()]);

QsoTransitionDefinition _spCancelAndRearm(
  QsoEventDefinition definition,
  SingleCallRunState state,
) => definition.transitionTo(state, [
  StopAudio(),
  UpdateRetryTimer(RetryTimerPolicy.arm),
]);

QsoTransitionDefinition _spNoCopy(
  QsoEventDefinition definition,
  SingleCallRunState state,
) => definition.transitionTo(state, [
  PlayMyAudio(spec: MyNoCopy()),
  AbandonAndFetchNext(reason: AbandonReason.noCopy, abandonedState: state),
]);

QsoTransitionDefinition _spReplaceRound(
  QsoEventDefinition definition,
  SingleCallRunState state,
  QsoCommand command,
) {
  final event = command as EvtRoundReplaced;
  final nextAnswer = event.nextAnswer;
  final next = SpListeningCq(
    copied: QsoPair(call: nextAnswer.callSign, exchange: nextAnswer.exchange),
    accentDir: event.pileupAccents[nextAnswer.callSign],
  );
  return definition.transitionTo(next, [
    _replaySpCq(next, resetStream: true),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

PlayRemoteAudio _replaySpCq(SpListeningCq state, {bool resetStream = false}) {
  return PlayRemoteAudio(
    playType: PlaySearchAndPounce(call: state.currentCallAnswer),
    voice: RemoteVoice(
      targetCall: state.currentCallAnswer,
      accentDir: state.accentDir,
    ),
    resetStream: resetStream,
  );
}

PlayRemoteAudio _spReply(
  SpWaitingHisExchange state, {
  bool resetStream = false,
}) {
  return PlayRemoteAudio(
    playType: PlayReplyToMyCall(exchange: state.currentExchangeAnswer),
    voice: RemoteVoice(
      targetCall: state.currentCallAnswer,
      accentDir: state.accentDir,
    ),
    resetStream: resetStream,
  );
}

/// Pounces on the station: our callsign, then his reply.
QsoTransitionDefinition _pounce(
  QsoEventDefinition definition,
  SpListeningCq state, {
  required bool autoFocusExchange,
}) {
  final waiting = SpWaitingHisExchange(
    copied: state.copied,
    accentDir: state.accentDir,
  );
  return definition.transitionTo(waiting, [
    PlayMyAudio(spec: MyCall()),
    _spReply(waiting),
    // Only ESM (`Enter`) moves the caret; `;` and F4 leave it untouched (D6).
    if (autoFocusExchange) MoveFocus(QsoFocusTarget.exchange),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

/// Commits the QSO, or repeats the station when the copy is incomplete.
QsoTransitionDefinition _spSubmit(
  QsoEventDefinition definition,
  SpWaitingHisExchange state,
  InputSnapshot input,
  String myExchange,
) {
  if (!input.hasCall || !input.hasExchange) {
    return definition.transitionTo(state, [
      _spReply(state, resetStream: true),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ]);
  }

  final copied = QsoPair(call: input.call, exchange: input.exchange);
  final signOff = SpSigningOff(
    copied: state.copied,
    submission: copied,
    myExchange: myExchange,
    accentDir: state.accentDir,
  );
  // Signing off is immediate: enqueue our exchange and his `TU` back to back
  // (~1 ms each), clear both fields, write the QSO and start the next CQ. Only
  // the round replacement waits for both clips to finish (or for Esc).
  return definition.transitionTo(signOff, [
    UpdateRetryTimer(RetryTimerPolicy.cancel),
    PlayMyAudio(spec: MyExchangeOnly(myExchange: myExchange)),
    PlayRemoteAudio(
      playType: PlayReceivedTu(),
      voice: RemoteVoice(targetCall: state.currentCallAnswer),
    ),
    ClearInput(),
    CommitQso(
      correct: state.copied,
      submitted: copied,
      accentDir: state.accentDir,
      marked: input.marked,
    ),
    AdvanceAfterSignOff(workedCallsign: state.currentCallAnswer),
  ]);
}
