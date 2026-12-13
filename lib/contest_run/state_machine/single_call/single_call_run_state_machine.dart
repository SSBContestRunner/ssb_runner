import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/pileup_matcher.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';

typedef QsoStateMachine =
    StateMachine<SingleCallRunState, QsoCommand, List<QsoEffect>>;
typedef QsoTransitionListener =
    TransitionListener<SingleCallRunState, QsoCommand, List<QsoEffect>>;
typedef QsoEventDefinition =
    EventTransitionDefinition<SingleCallRunState, QsoCommand, List<QsoEffect>>;
typedef QsoTransitionDefinition =
    TransitionDefinition<SingleCallRunState, List<QsoEffect>>;

const _postReportPause = Duration(milliseconds: 500);

/// Exhaustive, side-effect producing Run / Pile-up state machine.
///
/// Every accepted command yields the next state *and* the complete list of
/// effects it implies, so audio, focus, timers and logging all follow from the
/// transition instead of being guessed in two different layers.
QsoStateMachine initSingleCallRunStateMachine({
  required SingleCallRunState initialState,
  required QsoTransitionListener transitionListener,
}) {
  return StateMachine.create((builder) {
    builder
      ..initialState = initialState
      ..state(WaitingCallCopy, (definition) {
        _registerCommon(definition);

        // Esc during F1 / F8 playback must cancel the pending skip, so the 10 s
        // listening timeout is re-armed here instead of staying cancelled.
        definition.on(CmdCancel, (state, event) {
          return definition.transitionTo(state, [
            StopAudio(),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceRound(definition, event as EvtRoundReplaced);
        });

        definition.on(CmdEnter, (state, event) {
          final eventVal = event as CmdEnter;
          return _submitFromWaitingCallCopy(
            definition,
            state as WaitingCallCopy,
            eventVal.input,
            eventVal.myExchange,
            focusOnComplete: QsoFocusTarget.exchange,
          );
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final eventVal = event as CmdSendCallAndMyExchange;
          return _submitFromWaitingCallCopy(
            definition,
            state as WaitingCallCopy,
            eventVal.input,
            eventVal.myExchange,
          );
        });

        definition.on(CmdSendHisCall, (state, event) {
          final stateVal = state as WaitingCallCopy;
          final input = (event as CmdSendHisCall).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [
              NotifyIgnoredShortcut(OperationEvent.hisCall),
            ]);
          }
          return definition.transitionTo(
            stateVal,
            _sendHisCallEffects(input.call),
          );
        });

        definition.on(CmdSendMyExchange, (state, event) {
          return definition.transitionTo(state, [
            NotifyIgnoredShortcut(OperationEvent.exch),
          ]);
        });

        definition.on(CmdAgain, (state, event) {
          final stateVal = state as WaitingCallCopy;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyAgn()),
            PlayRemoteAudio(
              playType: _waitingPlayType(stateVal),
              targetCall: stateVal.currentCallAnswer,
              accentDir: stateVal.pileupAccents[stateVal.currentCallAnswer],
              pileupAccents: stateVal.pileupAccents,
            ),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.cq),
          );
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.noCopy),
          );
        });

        definition.on(EvtIdleTimeout, (state, event) {
          final stateVal = state as WaitingCallCopy;
          // Retry restores every audible caller: an ambiguous divergence must not
          // keep the round narrowed forever.
          final restored = WaitingCallCopy(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            pileupCallsigns: stateVal.pileupCallsigns,
            pileupExchanges: stateVal.pileupExchanges,
            pileupAccents: stateVal.pileupAccents,
          );
          return definition.transitionTo(restored, [
            _replayWaitingCallCopy(restored),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(EvtTxCompleted, (state, event) {
          final stateVal = state as WaitingCallCopy;
          final eventVal = event as EvtTxCompleted;
          if (eventVal.kind != TxKind.hisCall) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          final sentCall = eventVal.sentCall;
          if (sentCall == null || sentCall.isEmpty) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          return _matchHisCallFromWaiting(definition, stateVal, sentCall);
        });
      })
      ..state(HeRepeatingCall, (definition) {
        _registerCommon(definition);

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceRound(definition, event as EvtRoundReplaced);
        });

        definition.on(CmdEnter, (state, event) {
          final eventVal = event as CmdEnter;
          return _submitFromRepeating(
            definition,
            state as HeRepeatingCall,
            eventVal.input,
            eventVal.myExchange,
            focusOnComplete: QsoFocusTarget.exchange,
          );
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final eventVal = event as CmdSendCallAndMyExchange;
          return _submitFromRepeating(
            definition,
            state as HeRepeatingCall,
            eventVal.input,
            eventVal.myExchange,
          );
        });

        definition.on(CmdSendHisCall, (state, event) {
          final stateVal = state as HeRepeatingCall;
          final input = (event as CmdSendHisCall).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [
              NotifyIgnoredShortcut(OperationEvent.hisCall),
            ]);
          }
          return definition.transitionTo(
            stateVal,
            _sendHisCallEffects(input.call),
          );
        });

        definition.on(CmdSendMyExchange, (state, event) {
          // D4: F2 must transmit the full report built from the current callsign
          // field instead of reusing the stale partial submitCall.
          final stateVal = state as HeRepeatingCall;
          final eventVal = event as CmdSendMyExchange;
          if (!eventVal.input.hasCall) {
            return definition.transitionTo(stateVal, [
              PlayRemoteAudio(
                playType: PlayCall(callToPlay: stateVal.currentCallAnswer),
                targetCall: stateVal.currentCallAnswer,
                accentDir: stateVal.accentDir,
                resetStream: true,
              ),
            ]);
          }
          final report = _reportState(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: eventVal.input.call,
            myExchange: eventVal.myExchange,
            includeCall: true,
            returnState: stateVal,
            accentDir: stateVal.accentDir,
          );
          return definition.transitionTo(report, _reportEffects(report));
        });

        definition.on(CmdAgain, (state, event) {
          final stateVal = state as HeRepeatingCall;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyAgn()),
            PlayRemoteAudio(
              playType: PlayCall(callToPlay: stateVal.currentCallAnswer),
              targetCall: stateVal.currentCallAnswer,
              accentDir: stateVal.accentDir,
            ),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.cq),
          );
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.noCopy),
          );
        });

        definition.on(EvtIdleTimeout, (state, event) {
          final stateVal = state as HeRepeatingCall;
          return definition.transitionTo(stateVal, [
            PlayRemoteAudio(
              playType: PlayCall(callToPlay: stateVal.currentCallAnswer),
              targetCall: stateVal.currentCallAnswer,
              accentDir: stateVal.accentDir,
              resetStream: true,
            ),
          ]);
        });

        definition.on(EvtTxCompleted, (state, event) {
          final stateVal = state as HeRepeatingCall;
          final eventVal = event as EvtTxCompleted;
          if (eventVal.kind != TxKind.hisCall) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          final sentCall = eventVal.sentCall;
          if (sentCall == null || sentCall.isEmpty) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          return _matchHisCallFromRepeating(definition, stateVal, sentCall);
        });
      })
      ..state(HeAskingMyExchange, (definition) {
        _registerCommon(definition);

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceRound(definition, event as EvtRoundReplaced);
        });

        definition.on(CmdEnter, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          final eventVal = event as CmdEnter;
          final dirty = eventVal.input.isCallDirty(stateVal.lastSentCall);
          final report = _reportState(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: dirty ? eventVal.input.call : stateVal.lastSentCall,
            myExchange: eventVal.myExchange,
            includeCall: dirty,
            returnState: stateVal,
            accentDir: stateVal.accentDir,
            focusOnComplete: QsoFocusTarget.exchange,
          );
          return definition.transitionTo(report, _reportEffects(report));
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          final eventVal = event as CmdSendCallAndMyExchange;
          final includeCall = eventVal.input.hasCall;
          final report = _reportState(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: includeCall
                ? eventVal.input.call
                : stateVal.lastSentCall,
            myExchange: eventVal.myExchange,
            includeCall: includeCall,
            returnState: stateVal,
            accentDir: stateVal.accentDir,
          );
          return definition.transitionTo(report, _reportEffects(report));
        });

        definition.on(CmdSendHisCall, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          final input = (event as CmdSendHisCall).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [
              NotifyIgnoredShortcut(OperationEvent.hisCall),
            ]);
          }
          return definition.transitionTo(
            stateVal,
            _sendHisCallEffects(input.call),
          );
        });

        definition.on(CmdSendMyExchange, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          final report = _reportState(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: stateVal.lastSentCall,
            myExchange: (event as CmdSendMyExchange).myExchange,
            includeCall: false,
            returnState: stateVal,
            accentDir: stateVal.accentDir,
          );
          return definition.transitionTo(report, _reportEffects(report));
        });

        definition.on(CmdAgain, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyAgn()),
            PlayRemoteAudio(
              playType: PlayNrRequest(includeMyCall: true),
              targetCall: stateVal.currentCallAnswer,
              accentDir: stateVal.accentDir,
            ),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.cq),
          );
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.noCopy),
          );
        });

        definition.on(EvtIdleTimeout, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          return definition.transitionTo(stateVal, [
            PlayRemoteAudio(
              playType: PlayNrRequest(includeMyCall: true),
              targetCall: stateVal.currentCallAnswer,
              accentDir: stateVal.accentDir,
              resetStream: true,
            ),
          ]);
        });

        definition.on(EvtTxCompleted, (state, event) {
          final stateVal = state as HeAskingMyExchange;
          final eventVal = event as EvtTxCompleted;
          if (eventVal.kind != TxKind.hisCall) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          final sentCall = eventVal.sentCall;
          if (sentCall == null || sentCall.isEmpty) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          if (sentCall == stateVal.lastSentCall) {
            return definition.transitionTo(stateVal, [
              PlayRemoteAudio(
                playType: PlayNrRequest(includeMyCall: true),
                targetCall: stateVal.currentCallAnswer,
                accentDir: stateVal.accentDir,
                resetStream: true,
              ),
            ]);
          }
          return _matchHisCallFromRepeating(
            definition,
            HeRepeatingCall(
              currentCallAnswer: stateVal.currentCallAnswer,
              currentExchangeAnswer: stateVal.currentExchangeAnswer,
              lastSentCall: stateVal.lastSentCall,
              accentDir: stateVal.accentDir,
            ),
            sentCall,
          );
        });
      })
      ..state(SendingMyReport, (definition) {
        _registerCommon(definition);

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceRound(definition, event as EvtRoundReplaced);
        });

        definition.on(CmdEnter, (state, event) {
          final stateVal = state as SendingMyReport;
          final eventVal = event as CmdEnter;
          return _resendWhileReporting(
            definition,
            stateVal,
            eventVal.input,
            eventVal.myExchange,
            focusOnComplete: QsoFocusTarget.exchange,
          );
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final stateVal = state as SendingMyReport;
          final eventVal = event as CmdSendCallAndMyExchange;
          return _resendWhileReporting(
            definition,
            stateVal,
            eventVal.input,
            eventVal.myExchange,
          );
        });

        definition.on(CmdCancel, (state, event) {
          final stateVal = state as SendingMyReport;
          return definition.transitionTo(stateVal.returnState, [
            StopAudio(),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.cq),
          );
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.noCopy),
          );
        });

        definition.on(EvtTxCompleted, (state, event) {
          final stateVal = state as SendingMyReport;
          final eventVal = event as EvtTxCompleted;
          if (eventVal.kind != TxKind.report) {
            return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
          final sentCall = eventVal.sentCall ?? stateVal.submitCall;
          final waiting = WaitingHisExchange(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            lastSentCall: sentCall,
            accentDir: stateVal.accentDir,
          );
          final focusOnComplete = stateVal.focusOnComplete;
          return definition.transitionTo(waiting, [
            _replyEffects(waiting),
            // Only ESM (`Enter`) moves the caret once the report finished (D6/D8).
            // A manual key inherited through a resend keeps the operator's focus.
            if (focusOnComplete != null) MoveFocus(focusOnComplete),
            UpdateRetryTimer(RetryTimerPolicy.arm),
          ]);
        });

        // D3: a pure-playback key must never truncate the running report.
        for (final type in const [CmdSendTu, CmdSendMyCall, CmdWorkedBefore]) {
          definition.on(type, (state, event) {
            return definition.transitionTo(state, const <QsoEffect>[]);
          });
        }
      })
      ..state(WaitingHisExchange, (definition) {
        _registerCommon(definition);

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceRound(definition, event as EvtRoundReplaced);
        });

        definition.on(CmdEnter, (state, event) {
          final stateVal = state as WaitingHisExchange;
          final eventVal = event as CmdEnter;
          return _submitFromWaitingHisExchange(
            definition,
            stateVal,
            eventVal.input,
            eventVal.myExchange,
            OperationEvent.submit,
            focusOnComplete: QsoFocusTarget.exchange,
          );
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          final stateVal = state as WaitingHisExchange;
          final eventVal = event as CmdSendCallAndMyExchange;
          if (!eventVal.input.hasCall) {
            return definition.transitionTo(stateVal, [
              _replyEffects(stateVal, resetStream: true),
            ]);
          }
          final report = _reportState(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: eventVal.input.call,
            myExchange: eventVal.myExchange,
            includeCall: true,
            returnState: stateVal,
            accentDir: stateVal.accentDir,
          );
          return definition.transitionTo(report, _reportEffects(report));
        });

        definition.on(CmdSendHisCall, (state, event) {
          final stateVal = state as WaitingHisExchange;
          final input = (event as CmdSendHisCall).input;
          if (!input.hasCall) {
            return definition.transitionTo(stateVal, [
              NotifyIgnoredShortcut(OperationEvent.hisCall),
            ]);
          }
          return definition.transitionTo(
            stateVal,
            _sendHisCallEffects(input.call),
          );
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
          final eventVal = event as CmdSendTu;
          if (!eventVal.input.hasCall || !eventVal.input.hasExchange) {
            return definition.transitionTo(stateVal, [
              PlayMyAudio(spec: MyTu()),
            ]);
          }
          return _submitFromWaitingHisExchange(
            definition,
            stateVal,
            eventVal.input,
            eventVal.myExchange,
            OperationEvent.tu,
          );
        });

        definition.on(CmdAgain, (state, event) {
          final stateVal = state as WaitingHisExchange;
          return definition.transitionTo(stateVal, [
            PlayMyAudio(spec: MyAgn()),
            _replyEffects(stateVal),
          ]);
        });

        definition.on(CmdCq, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.cq),
          );
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(
            state,
            _abandonEffects(state, AbandonReason.noCopy),
          );
        });

        definition.on(EvtIdleTimeout, (state, event) {
          final stateVal = state as WaitingHisExchange;
          return definition.transitionTo(stateVal, [
            _replyEffects(stateVal, resetStream: true),
          ]);
        });

        definition.on(EvtTxCompleted, (state, event) {
          final stateVal = state as WaitingHisExchange;
          final eventVal = event as EvtTxCompleted;
          switch (eventVal.kind) {
            case TxKind.hisCall:
              final sentCall = eventVal.sentCall;
              if (sentCall == null || sentCall.isEmpty) {
                return definition.transitionTo(stateVal, const <QsoEffect>[]);
              }
              final updated = WaitingHisExchange(
                currentCallAnswer: stateVal.currentCallAnswer,
                currentExchangeAnswer: stateVal.currentExchangeAnswer,
                lastSentCall: sentCall,
                accentDir: stateVal.accentDir,
              );
              return definition.transitionTo(updated, [
                _replyEffects(updated, resetStream: true),
              ]);
            case TxKind.exchangeOnly:
              return definition.transitionTo(stateVal, [
                _replyEffects(stateVal, resetStream: true),
              ]);
            case TxKind.report:
            case TxKind.signingOff:
              return definition.transitionTo(stateVal, const <QsoEffect>[]);
          }
        });
      })
      ..state(SigningOff, (definition) {
        _registerCommon(definition);

        definition.on(EvtRoundReplaced, (state, event) {
          return _replaceRound(definition, event as EvtRoundReplaced);
        });

        // A committed QSO is never undone: the sign-off clip may only be stopped.
        definition.on(CmdCq, (state, event) {
          return definition.transitionTo(state, const <QsoEffect>[]);
        });

        definition.on(CmdNoCopy, (state, event) {
          return definition.transitionTo(state, const <QsoEffect>[]);
        });

        definition.on(CmdEnter, (state, event) {
          return definition.transitionTo(state, [
            NotifyIgnoredShortcut(OperationEvent.submit),
          ]);
        });

        definition.on(CmdSendCallAndMyExchange, (state, event) {
          return definition.transitionTo(state, [
            NotifyIgnoredShortcut(OperationEvent.hisCallAndMyExchange),
          ]);
        });

        // D3: the QSO is already logged, so F3 / F4 / F6 must not interrupt the
        // sign-off clip.
        for (final type in const [CmdSendTu, CmdSendMyCall, CmdWorkedBefore]) {
          definition.on(type, (state, event) {
            return definition.transitionTo(state, const <QsoEffect>[]);
          });
        }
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
              ..._transitionFields(transition.to),
              ..._commandFields(transition.event),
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

/// Effects that enter [state] when it is created outside a transition, i.e. as
/// the very first question of a run.
List<QsoEffect> initialEffectsFor(SingleCallRunState state) {
  return switch (state) {
    WaitingCallCopy s => [
      _replayWaitingCallCopy(s),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ],
    SpListeningCq s => [
      PlayRemoteAudio(
        playType: PlaySearchAndPounce(call: s.currentCallAnswer),
        targetCall: s.currentCallAnswer,
        accentDir: s.accentDir,
        resetStream: true,
      ),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ],
    _ => const <QsoEffect>[],
  };
}

// region shared helpers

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

void _registerCommon(QsoEventDefinition definition) {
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
}

QsoTransitionDefinition _replaceRound(
  QsoEventDefinition definition,
  EvtRoundReplaced event,
) {
  final answer = event.nextAnswer;
  final next = WaitingCallCopy(
    currentCallAnswer: answer.callSign,
    currentExchangeAnswer: answer.exchange,
    pileupCallsigns: answer.pileupCallsigns,
    pileupExchanges: answer.pileupExchanges,
    pileupAccents: event.pileupAccents,
  );
  return definition.transitionTo(next, [
    _replayWaitingCallCopy(next),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

AudioPlayType _waitingPlayType(WaitingCallCopy state) {
  return state.pileupCallsigns.length > 1
      ? PlayPileup(calls: state.pileupCallsigns)
      : PlayCall(callToPlay: state.currentCallAnswer);
}

PlayRemoteAudio _replayWaitingCallCopy(WaitingCallCopy state) {
  return PlayRemoteAudio(
    playType: _waitingPlayType(state),
    targetCall: state.currentCallAnswer,
    // Single-caller rounds carry their locked accent directly; pile-up rounds
    // read it from `pileupAccents` and ignore this field.
    accentDir: state.pileupAccents[state.currentCallAnswer],
    pileupAccents: state.pileupAccents,
    resetStream: true,
  );
}

PlayRemoteAudio _replyEffects(
  WaitingHisExchange state, {
  bool resetStream = false,
}) {
  final correct = state.lastSentCall == state.currentCallAnswer;
  return PlayRemoteAudio(
    playType: correct
        ? PlayExchange(exchange: state.currentExchangeAnswer, isMe: false)
        : PlayCallExchange(
            call: state.currentCallAnswer,
            exchange: state.currentExchangeAnswer,
            isMe: false,
          ),
    targetCall: state.currentCallAnswer,
    accentDir: state.accentDir,
    resetStream: resetStream,
  );
}

List<QsoEffect> _sendHisCallEffects(String call) {
  return [
    PlayMyAudio(
      spec: MyHisCall(call: call),
      onComplete: EvtTxCompleted(kind: TxKind.hisCall, sentCall: call),
    ),
  ];
}

SendingMyReport _reportState({
  required String currentCallAnswer,
  required String currentExchangeAnswer,
  required String submitCall,
  required String myExchange,
  required bool includeCall,
  required SingleCallRunState returnState,
  String? accentDir,
  QsoFocusTarget? focusOnComplete,
}) {
  return SendingMyReport(
    currentCallAnswer: currentCallAnswer,
    currentExchangeAnswer: currentExchangeAnswer,
    submitCall: submitCall,
    myExchange: myExchange,
    includeCall: includeCall,
    returnState: returnState,
    accentDir: accentDir,
    focusOnComplete: focusOnComplete,
  );
}

List<QsoEffect> _reportEffects(SendingMyReport state) {
  return [
    UpdateRetryTimer(RetryTimerPolicy.cancel),
    PlayMyAudio(
      spec: state.includeCall
          ? MyCallAndExchange(
              call: state.submitCall,
              myExchange: state.myExchange,
            )
          : MyExchangeOnly(myExchange: state.myExchange),
      onComplete: EvtTxCompleted(
        kind: TxKind.report,
        sentCall: state.submitCall,
      ),
      postDelay: _postReportPause,
    ),
  ];
}

List<QsoEffect> _signOffEffects(SigningOff state) {
  // Signing off is immediate: enqueue `TU QRZ` (~1 ms), clear both fields,
  // write the QSO and start the next question right away. Only the round
  // replacement waits for the clip to finish (or for Esc to stop it).
  return [
    UpdateRetryTimer(RetryTimerPolicy.cancel),
    PlayMyAudio(spec: MyTu(correctedCall: state.correctedCall)),
    ClearInput(),
    CommitQso(
      correctCall: state.currentCallAnswer,
      correctExchange: state.currentExchangeAnswer,
      submitCall: state.correctedCall ?? state.submitCall,
      submitExchange: state.submitExchange,
      accentDir: state.accentDir,
    ),
    AdvanceAfterSignOff(workedCallsign: state.currentCallAnswer),
  ];
}

List<QsoEffect> _abandonEffects(
  SingleCallRunState state,
  AbandonReason reason,
) {
  return [
    UpdateRetryTimer(RetryTimerPolicy.cancel),
    PlayMyAudio(spec: reason == AbandonReason.cq ? MyCq() : MyNoCopy()),
    AbandonAndFetchNext(reason: reason, abandonedState: state),
  ];
}

QsoTransitionDefinition _submitFromWaitingCallCopy(
  QsoEventDefinition definition,
  WaitingCallCopy state,
  InputSnapshot input,
  String myExchange, {
  QsoFocusTarget? focusOnComplete,
}) {
  if (!input.hasCall) {
    return definition.transitionTo(state, [_replayWaitingCallCopy(state)]);
  }

  final match = _matchWaitingCallsign(state, input.call);
  if (match is PileupMatchAmbiguous) {
    final narrowed = WaitingCallCopy(
      currentCallAnswer: state.currentCallAnswer,
      currentExchangeAnswer: state.currentExchangeAnswer,
      pileupCallsigns: state.pileupCallsigns,
      pileupExchanges: state.pileupExchanges,
      pileupAccents: state.pileupAccents,
      narrowedCallsigns: match.candidates,
    );
    return definition.transitionTo(narrowed, [
      PlayRemoteAudio(
        playType: PlayPileup(calls: match.candidates),
        targetCall: narrowed.currentCallAnswer,
        pileupAccents: narrowed.pileupAccents,
        resetStream: true,
      ),
    ]);
  }

  final targetCall = switch (match) {
    PileupMatchExact(:final callsign) => callsign,
    PileupMatchPartial(:final callsign) => callsign,
    PileupMatchNone() => state.currentCallAnswer,
    PileupMatchAmbiguous() => state.currentCallAnswer,
  };
  final report = _reportState(
    currentCallAnswer: targetCall,
    currentExchangeAnswer: state.exchangeFor(targetCall),
    submitCall: input.call,
    myExchange: myExchange,
    includeCall: true,
    returnState: state,
    accentDir: state.pileupAccents[targetCall],
    focusOnComplete: focusOnComplete,
  );
  return definition.transitionTo(report, _reportEffects(report));
}

QsoTransitionDefinition _matchHisCallFromWaiting(
  QsoEventDefinition definition,
  WaitingCallCopy state,
  String sentCall,
) {
  final match = _matchWaitingCallsign(state, sentCall);
  switch (match) {
    case PileupMatchExact(:final callsign):
      final ask = HeAskingMyExchange(
        currentCallAnswer: callsign,
        currentExchangeAnswer: state.exchangeFor(callsign),
        lastSentCall: sentCall,
        isPlayMyCall: false,
        accentDir: state.pileupAccents[callsign],
      );
      return definition.transitionTo(ask, [
        PlayRemoteAudio(
          playType: PlayNrRequest(includeMyCall: false),
          targetCall: ask.currentCallAnswer,
          accentDir: ask.accentDir,
          resetStream: true,
        ),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
    case PileupMatchPartial(:final callsign):
      final repeat = HeRepeatingCall(
        currentCallAnswer: callsign,
        currentExchangeAnswer: state.exchangeFor(callsign),
        lastSentCall: sentCall,
        pileupCallsigns: state.pileupCallsigns,
        pileupExchanges: state.pileupExchanges,
        pileupAccents: state.pileupAccents,
        accentDir: state.pileupAccents[callsign],
      );
      return definition.transitionTo(repeat, [
        PlayRemoteAudio(
          playType: PlayCall(callToPlay: repeat.currentCallAnswer),
          targetCall: repeat.currentCallAnswer,
          accentDir: repeat.accentDir,
          resetStream: true,
        ),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
    case PileupMatchAmbiguous(:final candidates):
      final narrowed = WaitingCallCopy(
        currentCallAnswer: state.currentCallAnswer,
        currentExchangeAnswer: state.currentExchangeAnswer,
        pileupCallsigns: state.pileupCallsigns,
        pileupExchanges: state.pileupExchanges,
        pileupAccents: state.pileupAccents,
        narrowedCallsigns: candidates,
      );
      return definition.transitionTo(narrowed, [
        PlayRemoteAudio(
          playType: PlayPileup(calls: candidates),
          targetCall: narrowed.currentCallAnswer,
          pileupAccents: narrowed.pileupAccents,
          resetStream: true,
        ),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
    case PileupMatchNone():
      return definition.transitionTo(state, [
        _replayWaitingCallCopy(state),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
  }
}

QsoTransitionDefinition _submitFromRepeating(
  QsoEventDefinition definition,
  HeRepeatingCall state,
  InputSnapshot input,
  String myExchange, {
  QsoFocusTarget? focusOnComplete,
}) {
  if (!input.hasCall) {
    return definition.transitionTo(state, [
      PlayRemoteAudio(
        playType: PlayCall(callToPlay: state.currentCallAnswer),
        targetCall: state.currentCallAnswer,
        accentDir: state.accentDir,
        resetStream: true,
      ),
    ]);
  }

  final match = _matchRepeatingCallsign(state, input.call);
  if (match is PileupMatchAmbiguous) {
    return _narrowedFromRepeating(definition, state, match.candidates);
  }

  final targetCall = switch (match) {
    PileupMatchExact(:final callsign) => callsign,
    PileupMatchPartial(:final callsign) => callsign,
    PileupMatchNone() => state.currentCallAnswer,
    PileupMatchAmbiguous() => state.currentCallAnswer,
  };
  final report = _reportState(
    currentCallAnswer: targetCall,
    currentExchangeAnswer: state.exchangeFor(targetCall),
    submitCall: input.call,
    myExchange: myExchange,
    includeCall: true,
    returnState: state,
    accentDir: _resolveRepeatAccent(state, targetCall),
    focusOnComplete: focusOnComplete,
  );
  return definition.transitionTo(report, _reportEffects(report));
}

QsoTransitionDefinition _matchHisCallFromRepeating(
  QsoEventDefinition definition,
  HeRepeatingCall state,
  String sentCall,
) {
  if (sentCall == state.currentCallAnswer) {
    final ask = HeAskingMyExchange(
      currentCallAnswer: state.currentCallAnswer,
      currentExchangeAnswer: state.currentExchangeAnswer,
      lastSentCall: sentCall,
      isPlayMyCall: false,
      accentDir: state.accentDir,
    );
    return definition.transitionTo(ask, [
      PlayRemoteAudio(
        playType: PlayNrRequest(includeMyCall: false),
        targetCall: ask.currentCallAnswer,
        accentDir: ask.accentDir,
        resetStream: true,
      ),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ]);
  }

  final match = _matchRepeatingCallsign(state, sentCall);
  switch (match) {
    case PileupMatchExact(:final callsign):
      final ask = HeAskingMyExchange(
        currentCallAnswer: callsign,
        currentExchangeAnswer: state.exchangeFor(callsign),
        lastSentCall: sentCall,
        isPlayMyCall: false,
        accentDir: _resolveRepeatAccent(state, callsign),
      );
      return definition.transitionTo(ask, [
        PlayRemoteAudio(
          playType: PlayNrRequest(includeMyCall: false),
          targetCall: ask.currentCallAnswer,
          accentDir: ask.accentDir,
          resetStream: true,
        ),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
    case PileupMatchPartial(:final callsign):
      final repeat = HeRepeatingCall(
        currentCallAnswer: callsign,
        currentExchangeAnswer: state.exchangeFor(callsign),
        lastSentCall: sentCall,
        pileupCallsigns: state.pileupCallsigns,
        pileupExchanges: state.pileupExchanges,
        pileupAccents: state.pileupAccents,
        accentDir: _resolveRepeatAccent(state, callsign),
      );
      return definition.transitionTo(repeat, [
        PlayRemoteAudio(
          playType: PlayCall(callToPlay: repeat.currentCallAnswer),
          targetCall: repeat.currentCallAnswer,
          accentDir: repeat.accentDir,
          resetStream: true,
        ),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
    case PileupMatchAmbiguous(:final candidates):
      return _narrowedFromRepeating(definition, state, candidates);
    case PileupMatchNone():
      final primaryCall = state.pileupCallsigns.isNotEmpty
          ? state.pileupCallsigns.first
          : state.currentCallAnswer;
      final waiting = WaitingCallCopy(
        currentCallAnswer: primaryCall,
        currentExchangeAnswer: state.exchangeFor(primaryCall),
        pileupCallsigns: state.pileupCallsigns,
        pileupExchanges: state.pileupExchanges,
        pileupAccents: state.pileupAccents,
      );
      return definition.transitionTo(waiting, [
        _replayWaitingCallCopy(waiting),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
  }
}

QsoTransitionDefinition _narrowedFromRepeating(
  QsoEventDefinition definition,
  HeRepeatingCall state,
  List<String> candidates,
) {
  final primaryCall = state.pileupCallsigns.isNotEmpty
      ? state.pileupCallsigns.first
      : state.currentCallAnswer;
  final narrowed = WaitingCallCopy(
    currentCallAnswer: primaryCall,
    currentExchangeAnswer: state.exchangeFor(primaryCall),
    pileupCallsigns: state.pileupCallsigns,
    pileupExchanges: state.pileupExchanges,
    pileupAccents: state.pileupAccents,
    narrowedCallsigns: candidates,
  );
  return definition.transitionTo(narrowed, [
    PlayRemoteAudio(
      playType: PlayPileup(calls: candidates),
      targetCall: narrowed.currentCallAnswer,
      pileupAccents: narrowed.pileupAccents,
      resetStream: true,
    ),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

QsoTransitionDefinition _resendWhileReporting(
  QsoEventDefinition definition,
  SendingMyReport state,
  InputSnapshot input,
  String myExchange, {
  QsoFocusTarget? focusOnComplete,
}) {
  // D1: a changed callsign immediately interrupts the report and restarts it
  // with the new callsign, keeping the original return phase.
  if (!input.isCallDirty(state.submitCall)) {
    return definition.transitionTo(state, const <QsoEffect>[]);
  }
  final report = _reportState(
    currentCallAnswer: state.currentCallAnswer,
    currentExchangeAnswer: state.currentExchangeAnswer,
    submitCall: input.call,
    myExchange: myExchange,
    includeCall: true,
    returnState: state.returnState,
    accentDir: state.accentDir,
    // The newest key wins: resending with Enter focuses the serial field,
    // resending with `;` never moves the caret (D6).
    focusOnComplete: focusOnComplete,
  );
  return definition.transitionTo(report, _reportEffects(report));
}

QsoTransitionDefinition _submitFromWaitingHisExchange(
  QsoEventDefinition definition,
  WaitingHisExchange state,
  InputSnapshot input,
  String myExchange,
  OperationEvent operation, {
  QsoFocusTarget? focusOnComplete,
}) {
  if (input.hasExchange) {
    if (!input.hasCall) {
      // P3: never log an exchange against a callsign that is not on screen.
      return definition.transitionTo(state, [
        _replyEffects(state, resetStream: true),
        NotifyIgnoredShortcut(operation),
      ]);
    }
    final dirty = input.isCallDirty(state.lastSentCall);
    final signOff = SigningOff(
      currentCallAnswer: state.currentCallAnswer,
      currentExchangeAnswer: state.currentExchangeAnswer,
      submitCall: state.lastSentCall,
      submitExchange: input.exchange,
      correctedCall: dirty ? input.call : null,
      accentDir: state.accentDir,
    );
    return definition.transitionTo(signOff, _signOffEffects(signOff));
  }

  if (input.isCallDirty(state.lastSentCall)) {
    final report = _reportState(
      currentCallAnswer: state.currentCallAnswer,
      currentExchangeAnswer: state.currentExchangeAnswer,
      submitCall: input.call,
      myExchange: myExchange,
      includeCall: true,
      returnState: state,
      accentDir: state.accentDir,
      focusOnComplete: focusOnComplete,
    );
    return definition.transitionTo(report, _reportEffects(report));
  }

  // D2: nothing was copied and the call is unchanged — let him repeat his
  // serial silently, without transmitting our AGN.
  return definition.transitionTo(state, [
    _replyEffects(state, resetStream: true),
  ]);
}

/// Matches [submit] against the narrowed ambiguous subset first (when active)
/// so silent callers cannot re-introduce ambiguity, falling back to the full
/// switchable pile-up when the operator targets a caller outside the subset.
PileupMatchResult _matchWaitingCallsign(WaitingCallCopy state, String submit) {
  final narrowed = state.narrowedCallsigns;
  if (narrowed != null && narrowed.length > 1) {
    final subsetPrimary = narrowed.contains(state.currentCallAnswer)
        ? state.currentCallAnswer
        : narrowed.first;
    final subsetMatch = matchPileupCallsign(
      submit: submit,
      pileupCallsigns: narrowed,
      primaryCallsign: subsetPrimary,
      isNarrowedSubset: true,
    );
    if (subsetMatch is! PileupMatchNone) {
      return subsetMatch;
    }
  }

  return matchPileupCallsign(
    submit: submit,
    pileupCallsigns: state.switchablePileupCallsigns,
    primaryCallsign: state.currentCallAnswer,
  );
}

PileupMatchResult _matchRepeatingCallsign(
  HeRepeatingCall state,
  String submit,
) {
  return matchPileupCallsign(
    submit: submit,
    pileupCallsigns: state.switchablePileupCallsigns,
    primaryCallsign: state.currentCallAnswer,
  );
}

String? _resolveRepeatAccent(HeRepeatingCall state, String targetCall) {
  return state.pileupAccents[targetCall] ??
      (targetCall == state.currentCallAnswer ? state.accentDir : null);
}

Map<String, Object?> _transitionFields(SingleCallRunState value) {
  return switch (value) {
    WaitingCallCopy state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'pileupCallsigns': state.pileupCallsigns,
    },
    HeRepeatingCall state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'lastSentCall': state.lastSentCall,
    },
    HeAskingMyExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'lastSentCall': state.lastSentCall,
      'isPlayMyCall': state.isPlayMyCall,
    },
    SendingMyReport state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'includeCall': state.includeCall,
      'returnState': state.returnState.runtimeType.toString(),
    },
    WaitingHisExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'lastSentCall': state.lastSentCall,
    },
    SigningOff state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'submitExchange': state.submitExchange,
    },
    SpListeningCq state => {'call': state.currentCallAnswer},
    SpWaitingHisExchange state => {'call': state.currentCallAnswer},
    SpSigningOff state => {'call': state.currentCallAnswer},
  };
}

Map<String, Object?> _commandFields(QsoCommand command) {
  return switch (command) {
    CmdEnter(:final input) ||
    CmdSendCallAndMyExchange(:final input) ||
    CmdSendHisCall(:final input) ||
    CmdSendMyExchange(:final input) ||
    CmdSendTu(
      :final input,
    ) => {'inputCall': input.call, 'inputExchange': input.exchange},
    CmdSendMyCall(:final input) => {
      'inputCall': input.call,
      'inputExchange': input.exchange,
    },
    EvtTxCompleted(:final kind, :final sentCall) => {
      'txKind': kind.name,
      'sentCall': sentCall,
    },
    _ => const <String, Object?>{},
  };
}

// endregion
