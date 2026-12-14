import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';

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
    builder
      ..initialState = initialState
      ..state(SpListeningCq, (definition) {
        _registerSpPassive(definition);

        // Esc during F8 playback cancels the pending skip and re-arms the
        // listening timeout so the same CQ keeps repeating.
        definition.on(CmdCancel, (state, event) {
          return definition.transitionTo(state, [
            StopAudio(),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(EvtRoundReplaced, (state, event) {
          final eventVal = event as EvtRoundReplaced;
          return _replaceSpRound(definition, eventVal);
        });

        definition.on(CmdEnter, (state, event) {
          final stateVal = state as SpListeningCq;
          final input = (event as CmdEnter).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [_replaySpCq(stateVal)]);
          }
          return _pounce(definition, stateVal, autoFocusExchange: true);
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final stateVal = state as SpListeningCq;
          final input = (event as CmdSendCallAndMyExchange).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [_replaySpCq(stateVal)]);
          }
          // D6: a manual `;` never steals focus from the operator.
          return _pounce(definition, stateVal, autoFocusExchange: false);
        });

        definition.on(CmdSendMyCall, (state, event) {
          final stateVal = state as SpListeningCq;
          final input = (event as CmdSendMyCall).input;
          // D3: F4 with a copied callsign is equivalent to Enter, except that the
          // manual key keeps the caret where the operator left it (D6).
          if (input.hasCall) {
            return _pounce(definition, stateVal, autoFocusExchange: false);
          }
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyCall()),
          ]);
        });

        definition.on(CmdAgain, (state, event) {
          final stateVal = state as SpListeningCq;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyAgn()),
            _replaySpCq(stateVal),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          final stateVal = state as SpListeningCq;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyCq()),
            _replaySpCq(stateVal),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(state, [
            PlayMyAudio(spec: MyNoCopy()),
            AbandonAndFetchNext(
              reason: AbandonReason.noCopy,
              abandonedState: state,
            ),
          ]);
        });

        definition.on(EvtIdleTimeout, (state, event) {
          return definition.transitionTo(state, [
            _replaySpCq(state as SpListeningCq, resetStream: true),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        // D3: F3 / F6 only play their clip while listening.
        definition.on(CmdSendTu, (state, event) {
          return definition.transitionTo(state, [PlayMyAudio(spec: MyTu())]);
        });
        definition.on(CmdWorkedBefore, (state, event) {
          return definition.transitionTo(state, [
            PlayMyAudio(spec: MyBefore()),
          ]);
        });
      })
      ..state(SpWaitingHisExchange, (definition) {
        _registerSpPassive(definition);

        // Esc during F8 playback cancels the pending skip and re-arms the
        // listening timeout so the same station keeps repeating.
        definition.on(CmdCancel, (state, event) {
          return definition.transitionTo(state, [
            StopAudio(),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceSpRound(definition, event as EvtRoundReplaced);
        });

        definition.on(CmdEnter, (state, event) {
          final eventVal = event as CmdEnter;
          return _submitOrRetrySp(
            definition,
            state as SpWaitingHisExchange,
            eventVal.input,
            eventVal.myExchange,
          );
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final eventVal = event as CmdSendCallAndMyExchange;
          return _submitOrRetrySp(
            definition,
            state as SpWaitingHisExchange,
            eventVal.input,
            eventVal.myExchange,
          );
        });

        definition.on(CmdSendMyExchange, (state, event) {
          final eventVal = event as CmdSendMyExchange;
          return _submitOrRetrySp(
            definition,
            state as SpWaitingHisExchange,
            eventVal.input,
            eventVal.myExchange,
          );
        });

        definition.on(CmdSendTu, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          final eventVal = event as CmdSendTu;
          if (eventVal.input.hasCall && eventVal.input.hasExchange) {
            return _submitOrRetrySp(
              definition,
              stateVal,
              eventVal.input,
              eventVal.myExchange,
            );
          }
          return definition.transitionTo(stateVal, [PlayMyAudio(spec: MyTu())]);
        });

        definition.on(CmdSendHisCall, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          final input = (event as CmdSendHisCall).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [
              NotifyIgnoredShortcut(OperationEvent.hisCall),
            ]);
          }
          return definition.transitionTo(stateVal, [
            PlayMyAudio(
              spec: MyHisCall(call: input.call),
              onComplete: EvtTxCompleted(
                kind: TxKind.hisCall,
                sentCall: input.call,
              ),
            ),
          ]);
        });

        definition.on(CmdSendMyCall, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyCall()),
            _spReply(stateVal),
          ]);
        });

        definition.on(CmdAgain, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyAgn()),
            _spReply(stateVal),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyCq()),
            _spReply(stateVal),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(state, [
            PlayMyAudio(spec: MyNoCopy()),
            AbandonAndFetchNext(
              reason: AbandonReason.noCopy,
              abandonedState: state,
            ),
          ]);
        });

        definition.on(EvtIdleTimeout, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          return definition.transitionTo(stateVal, [
            _spReply(stateVal, resetStream: true),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(EvtTxCompleted, (state, event) {
          final stateVal = state as SpWaitingHisExchange;
          final eventVal = event as EvtTxCompleted;
          if (eventVal.kind != TxKind.hisCall) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          return definition.transitionTo(stateVal, [
            _spReply(stateVal, resetStream: true),
          ]);
        });

        // D3: F6 only plays its clip while waiting for his serial.
        definition.on(CmdWorkedBefore, (state, event) {
          return definition.transitionTo(state, [
            PlayMyAudio(spec: MyBefore()),
          ]);
        });
      })
      ..state(SpSigningOff, (definition) {
        _registerSpPassive(definition);

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceSpRound(definition, event as EvtRoundReplaced);
        });

        // The QSO is already logged: only Esc may stop the sign-off audio.
        definition.on(CmdWipe, (state, event) {
          return definition.transitionTo(state, [ClearInput()]);
        });
      })
      ..onTransition((transition) {
        if (transition
            is TransitionValid<
              SingleCallRunState,
              QsoCommand,
              List<QsoEffect>
            >) {
          log.info(
            'onTransition: from=${transition.from.runtimeType} to=${transition.to.runtimeType} event=${transition.event.runtimeType}',
            tag: 'contest.state',
            fields: {
              'call': switch (transition.to) {
                SpListeningCq s => s.currentCallAnswer,
                SpWaitingHisExchange s => s.currentCallAnswer,
                SpSigningOff s => s.currentCallAnswer,
                _ => null,
              },
              'effects': [
                for (final effect
                    in transition.sideEffect ?? const <QsoEffect>[])
                  effect.runtimeType.toString(),
              ],
            },
          );
        } else {
          log.warn(
            'dropped: no handler for ${transition.event.runtimeType} in ${transition.from.runtimeType}',
            tag: 'contest.state',
          );
        }
        transitionListener(transition);
      });
  });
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

QsoTransitionDefinition _replaceSpRound(
  QsoEventDefinition definition,
  EvtRoundReplaced event,
) {
  final next = SpListeningCq(
    currentCallAnswer: event.nextAnswer.callSign,
    currentExchangeAnswer: event.nextAnswer.exchange,
    accentDir: event.pileupAccents[event.nextAnswer.callSign],
  );
  return definition.transitionTo(next, [
    _replaySpCq(next, resetStream: true),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

PlayRemoteAudio _replaySpCq(SpListeningCq state, {bool resetStream = false}) {
  return PlayRemoteAudio(
    playType: PlaySearchAndPounce(call: state.currentCallAnswer),
    targetCall: state.currentCallAnswer,
    accentDir: state.accentDir,
    resetStream: resetStream,
  );
}

PlayRemoteAudio _spReply(
  SpWaitingHisExchange state, {
  bool resetStream = false,
}) {
  return PlayRemoteAudio(
    playType: PlayReplyToMyCall(exchange: state.currentExchangeAnswer),
    targetCall: state.currentCallAnswer,
    accentDir: state.accentDir,
    resetStream: resetStream,
  );
}

QsoTransitionDefinition _pounce(
  QsoEventDefinition definition,
  SpListeningCq state, {
  required bool autoFocusExchange,
}) {
  final waiting = SpWaitingHisExchange(
    currentCallAnswer: state.currentCallAnswer,
    currentExchangeAnswer: state.currentExchangeAnswer,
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

QsoTransitionDefinition _submitOrRetrySp(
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

  final signOff = SpSigningOff(
    currentCallAnswer: state.currentCallAnswer,
    currentExchangeAnswer: state.currentExchangeAnswer,
    submitCall: input.call,
    submitExchange: input.exchange,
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
      targetCall: state.currentCallAnswer,
    ),
    ClearInput(),
    CommitQso(
      correctCall: state.currentCallAnswer,
      correctExchange: state.currentExchangeAnswer,
      submitCall: input.call,
      submitExchange: input.exchange,
      accentDir: state.accentDir,
    ),
    AdvanceAfterSignOff(workedCallsign: state.currentCallAnswer),
  ]);
}
