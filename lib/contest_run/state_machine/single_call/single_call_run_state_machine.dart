import 'package:ssb_runner/common/calculate_list_diff.dart';
import 'package:ssb_runner/contest_run/pileup_matcher.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';

StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
initSingleCallRunStateMachine({
  required SingleCallRunState initialState,
  required TransitionListener<SingleCallRunState, SingleCallRunEvent, Null>
  transitionListener,
}) {
  return StateMachine.create((builder) {
    builder.initialState(initialState);

    builder.state(WaitingSubmitCall, (definition) {
      definition.on(WorkedBefore, (state, event) {
        final eventVal = event as WorkedBefore;
        final currentCallAnswer = eventVal.nextCallAnswer;
        final currentExchangeAnswer = eventVal.nextExchangeAnswer;

        return definition.transitionTo(
          WaitingSubmitCall(
            currentCallAnswer: currentCallAnswer,
            currentExchangeAnswer: currentExchangeAnswer,
            pileupCallsigns: eventVal.pileupCallsigns,
            pileupExchanges: eventVal.pileupExchanges,
            pileupAccents: eventVal.pileupAccents,
          ),
        );
      });

      definition.on(Retry, (state, event) {
        final stateVal = state as WaitingSubmitCall;

        // Rebuild from the answer rather than copying `audioPlayType`: a
        // mis-copied or narrowed submission may have replaced the full mix,
        // and CQ/AGN/timeout retries must restore every audible caller.
        return definition.transitionTo(
          WaitingSubmitCall(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            pileupCallsigns: stateVal.pileupCallsigns,
            pileupExchanges: stateVal.pileupExchanges,
            pileupAccents: stateVal.pileupAccents,
          ),
        );
      });

      definition.on(SubmitCallAndHisExchange, (state, event) {
        final stateVal = state as WaitingSubmitCall;
        final eventVal = event as SubmitCallAndHisExchange;
        final submitCall = eventVal.call;
        final myExchange = eventVal.myExchange;

        final match = _matchWaitingCallsign(stateVal, submitCall);

        if (match is PileupMatchAmbiguous) {
          // Multiple callers match this partial copy: replay only the matching
          // subset so the operator can disambiguate without locking onto the
          // wrong station.
          return definition.transitionTo(
            WaitingSubmitCall(
              currentCallAnswer: stateVal.currentCallAnswer,
              currentExchangeAnswer: stateVal.currentExchangeAnswer,
              pileupCallsigns: stateVal.pileupCallsigns,
              pileupExchanges: stateVal.pileupExchanges,
              pileupAccents: stateVal.pileupAccents,
              narrowedCallsigns: match.candidates,
              audioPlayType: PlayPileup(calls: match.candidates),
            ),
          );
        }

        final targetCall = switch (match) {
          PileupMatchExact(:final callsign) => callsign,
          PileupMatchPartial(:final callsign) => callsign,
          PileupMatchNone() => stateVal.currentCallAnswer,
          PileupMatchAmbiguous() => stateVal.currentCallAnswer,
        };
        final targetExchange = stateVal.exchangeFor(targetCall);
        final targetAccent = stateVal.pileupAccents[targetCall];

        return definition.transitionTo(
          ReportMyExchange(
            currentCallAnswer: targetCall,
            currentExchangeAnswer: targetExchange,
            submitCall: submitCall,
            myExchange: myExchange,
            audioPlayType: PlayCallExchange(
              call: submitCall,
              exchange: myExchange,
              isMe: true,
            ),
            isOperateInput: eventVal.isOperateInput,
            accentDir: targetAccent,
          ),
        );
      });

      definition.on(NoCopy, (state, event) {
        return definition.transitionTo(_noCopyRound(event as NoCopy));
      });

      definition.on(AbandonQso, (state, event) {
        return definition.transitionTo(_abandonedRound(event as AbandonQso));
      });

      definition.on(SubmitCall, (state, event) {
        final stateVal = state as WaitingSubmitCall;
        final submitCall = (event as SubmitCall).call;
        final match = _matchWaitingCallsign(stateVal, submitCall);

        switch (match) {
          case PileupMatchExact(:final callsign):
            return definition.transitionTo(
              HeAskForExchange(
                currentCallAnswer: callsign,
                currentExchangeAnswer: stateVal.exchangeFor(callsign),
                submitCall: submitCall,
                isPlayMyCall: false,
                accentDir: stateVal.pileupAccents[callsign],
              ),
            );
          case PileupMatchPartial(:final callsign):
            return definition.transitionTo(
              HeRepeatCorrectCallAnswer(
                currentCallAnswer: callsign,
                currentExchangeAnswer: stateVal.exchangeFor(callsign),
                submitCall: submitCall,
                pileupCallsigns: stateVal.pileupCallsigns,
                pileupExchanges: stateVal.pileupExchanges,
                pileupAccents: stateVal.pileupAccents,
                accentDir: stateVal.pileupAccents[callsign],
              ),
            );
          case PileupMatchAmbiguous(:final candidates):
            return definition.transitionTo(
              WaitingSubmitCall(
                currentCallAnswer: stateVal.currentCallAnswer,
                currentExchangeAnswer: stateVal.currentExchangeAnswer,
                pileupCallsigns: stateVal.pileupCallsigns,
                pileupExchanges: stateVal.pileupExchanges,
                pileupAccents: stateVal.pileupAccents,
                narrowedCallsigns: candidates,
                audioPlayType: PlayPileup(calls: candidates),
              ),
            );
          case PileupMatchNone():
            // A wildly wrong copy keeps them calling: replay the pileup (or the
            // single call) with the default audio for this answer instead of
            // silencing the round.
            return definition.transitionTo(
              WaitingSubmitCall(
                currentCallAnswer: stateVal.currentCallAnswer,
                currentExchangeAnswer: stateVal.currentExchangeAnswer,
                pileupCallsigns: stateVal.pileupCallsigns,
                pileupExchanges: stateVal.pileupExchanges,
                pileupAccents: stateVal.pileupAccents,
              ),
            );
        }
      });
    });

    builder.state(HeAskForExchange, (definition) {
      definition.on(Retry, (state, event) {
        state as HeAskForExchange;
        return definition.transitionTo(state.copyWith(isPlayMyCall: true));
      });

      definition.on(AbandonQso, (state, event) {
        return definition.transitionTo(_abandonedRound(event as AbandonQso));
      });

      definition.on(NoCopy, (state, event) {
        return definition.transitionTo(_noCopyRound(event as NoCopy));
      });

      definition.on(SubmitHisExchange, (state, event) {
        state as HeAskForExchange;

        return definition.transitionTo(
          WaitingSubmitMyExchange(
            currentCallAnswer: state.currentCallAnswer,
            currentExchangeAnswer: state.currentExchangeAnswer,
            submitCall: state.submitCall,
            audioPlayType: PlayExchange(
              exchange: state.currentExchangeAnswer,
              isMe: false,
            ),
            isOperateInput: false,
            accentDir: state.accentDir,
          ),
        );
      });
    });

    builder.state(HeRepeatCorrectCallAnswer, (definition) {
      definition.on(Retry, (state, event) {
        return definition.transitionTo(state);
      });

      definition.on(AbandonQso, (state, event) {
        return definition.transitionTo(_abandonedRound(event as AbandonQso));
      });

      definition.on(NoCopy, (state, event) {
        return definition.transitionTo(_noCopyRound(event as NoCopy));
      });

      definition.on(SubmitCall, (state, event) {
        final stateVal = state as HeRepeatCorrectCallAnswer;
        final submitCall = (event as SubmitCall).call;

        if (submitCall == stateVal.currentCallAnswer) {
          return definition.transitionTo(
            HeAskForExchange(
              currentCallAnswer: stateVal.currentCallAnswer,
              currentExchangeAnswer: stateVal.currentExchangeAnswer,
              submitCall: submitCall,
              isPlayMyCall: false,
              accentDir: stateVal.accentDir,
            ),
          );
        }

        final primaryCall = stateVal.pileupCallsigns.isNotEmpty
            ? stateVal.pileupCallsigns.first
            : stateVal.currentCallAnswer;
        final match = matchPileupCallsign(
          submit: submitCall,
          pileupCallsigns: stateVal.switchablePileupCallsigns,
          primaryCallsign: stateVal.currentCallAnswer,
        );

        switch (match) {
          case PileupMatchExact(:final callsign):
            return definition.transitionTo(
              HeAskForExchange(
                currentCallAnswer: callsign,
                currentExchangeAnswer: stateVal.exchangeFor(callsign),
                submitCall: submitCall,
                isPlayMyCall: false,
                accentDir: _resolveRepeatAccent(stateVal, callsign),
              ),
            );
          case PileupMatchPartial(:final callsign):
            return definition.transitionTo(
              HeRepeatCorrectCallAnswer(
                currentCallAnswer: callsign,
                currentExchangeAnswer: stateVal.exchangeFor(callsign),
                submitCall: submitCall,
                pileupCallsigns: stateVal.pileupCallsigns,
                pileupExchanges: stateVal.pileupExchanges,
                pileupAccents: stateVal.pileupAccents,
                accentDir: _resolveRepeatAccent(stateVal, callsign),
              ),
            );
          case PileupMatchAmbiguous(:final candidates):
            return definition.transitionTo(
              WaitingSubmitCall(
                currentCallAnswer: primaryCall,
                currentExchangeAnswer: stateVal.exchangeFor(primaryCall),
                pileupCallsigns: stateVal.pileupCallsigns,
                pileupExchanges: stateVal.pileupExchanges,
                pileupAccents: stateVal.pileupAccents,
                narrowedCallsigns: candidates,
                audioPlayType: PlayPileup(calls: candidates),
              ),
            );
          case PileupMatchNone():
            return definition.transitionTo(
              WaitingSubmitCall(
                currentCallAnswer: primaryCall,
                currentExchangeAnswer: stateVal.exchangeFor(primaryCall),
                pileupCallsigns: stateVal.pileupCallsigns,
                pileupExchanges: stateVal.pileupExchanges,
                pileupAccents: stateVal.pileupAccents,
              ),
            );
        }
      });

      definition.on(SubmitCallAndHisExchange, (state, event) {
        final stateVal = state as HeRepeatCorrectCallAnswer;
        final eventVal = event as SubmitCallAndHisExchange;

        final primaryCall = stateVal.pileupCallsigns.isNotEmpty
            ? stateVal.pileupCallsigns.first
            : stateVal.currentCallAnswer;
        final match = matchPileupCallsign(
          submit: eventVal.call,
          pileupCallsigns: stateVal.switchablePileupCallsigns,
          primaryCallsign: stateVal.currentCallAnswer,
        );

        if (match is PileupMatchAmbiguous) {
          return definition.transitionTo(
            WaitingSubmitCall(
              currentCallAnswer: primaryCall,
              currentExchangeAnswer: stateVal.exchangeFor(primaryCall),
              pileupCallsigns: stateVal.pileupCallsigns,
              pileupExchanges: stateVal.pileupExchanges,
              pileupAccents: stateVal.pileupAccents,
              narrowedCallsigns: match.candidates,
              audioPlayType: PlayPileup(calls: match.candidates),
            ),
          );
        }

        final targetCall = switch (match) {
          PileupMatchExact(:final callsign) => callsign,
          PileupMatchPartial(:final callsign) => callsign,
          PileupMatchNone() => stateVal.currentCallAnswer,
          PileupMatchAmbiguous() => stateVal.currentCallAnswer,
        };

        return definition.transitionTo(
          ReportMyExchange(
            currentCallAnswer: targetCall,
            currentExchangeAnswer: stateVal.exchangeFor(targetCall),
            submitCall: eventVal.call,
            myExchange: eventVal.myExchange,
            audioPlayType: PlayCallExchange(
              call: eventVal.call,
              exchange: eventVal.myExchange,
              isMe: true,
            ),
            isOperateInput: eventVal.isOperateInput,
            accentDir: _resolveRepeatAccent(stateVal, targetCall),
          ),
        );
      });

      definition.on(SubmitHisExchange, (state, event) {
        state as HeRepeatCorrectCallAnswer;
        return definition.transitionTo(
          WaitingSubmitMyExchange(
            currentCallAnswer: state.currentCallAnswer,
            currentExchangeAnswer: state.currentExchangeAnswer,
            submitCall: state.submitCall,
            audioPlayType: PlayExchange(
              exchange: state.currentExchangeAnswer,
              isMe: false,
            ),
            isOperateInput: false,
            accentDir: state.accentDir,
          ),
        );
      });
    });

    builder.state(ReportMyExchange, (definition) {
      definition.on(AbandonQso, (state, event) {
        return definition.transitionTo(_abandonedRound(event as AbandonQso));
      });

      definition.on(NoCopy, (state, event) {
        return definition.transitionTo(_noCopyRound(event as NoCopy));
      });

      definition.on(ReceiveExchange, (state, event) {
        state as ReportMyExchange;

        return definition.transitionTo(
          WaitingSubmitMyExchange(
            currentCallAnswer: state.currentCallAnswer,
            currentExchangeAnswer: state.currentExchangeAnswer,
            submitCall: state.submitCall,
            audioPlayType: _calcuateSingleCallAudioPlayType(
              state.submitCall,
              state.currentCallAnswer,
              state.currentExchangeAnswer,
            ),
            isOperateInput: state.isOperateInput,
            accentDir: state.accentDir,
          ),
        );
      });
    });

    builder.state(WaitingSubmitMyExchange, (definition) {
      definition.on(AbandonQso, (state, event) {
        return definition.transitionTo(_abandonedRound(event as AbandonQso));
      });

      definition.on(Retry, (state, event) {
        final stateVal = state as WaitingSubmitMyExchange;

        return definition.transitionTo(
          WaitingSubmitMyExchange(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: stateVal.submitCall,
            audioPlayType: stateVal.audioPlayType,
            isOperateInput: stateVal.isOperateInput,
            accentDir: stateVal.accentDir,
          ),
        );
      });

      definition.on(SubmitMyExchange, (state, event) {
        final stateVal = state as WaitingSubmitMyExchange;
        final eventVal = event as SubmitMyExchange;

        // The operator may correct the callsign while copying the exchange;
        // only then is the corrected call announced before signing off.
        final correctedCall =
            eventVal.call.isNotEmpty && eventVal.call != stateVal.submitCall
            ? eventVal.call
            : null;

        return definition.transitionTo(
          QsoEnd(
            currentCallAnswer: stateVal.currentCallAnswer,
            currentExchangeAnswer: stateVal.currentExchangeAnswer,
            submitCall: stateVal.submitCall,
            submitExchange: eventVal.exchange,
            correctedCall: correctedCall,
            accentDir: stateVal.accentDir,
          ),
        );
      });

      definition.on(NoCopy, (state, event) {
        return definition.transitionTo(_noCopyRound(event as NoCopy));
      });
    });

    builder.state(QsoEnd, (definition) {
      definition.on(NextCall, (state, event) {
        final eventVal = event as NextCall;

        return definition.transitionTo(
          WaitingSubmitCall(
            currentCallAnswer: eventVal.callAnswer,
            currentExchangeAnswer: eventVal.exchangeAnswer,
            pileupCallsigns: eventVal.pileupCallsigns,
            pileupExchanges: eventVal.pileupExchanges,
            pileupAccents: eventVal.pileupAccents,
          ),
        );
      });
    });

    builder.onTransition((transition) {
      if (transition
          is TransitionValid<SingleCallRunState, SingleCallRunEvent, Null>) {
        log.info(
          'onTransition: from=${transition.from.runtimeType} to=${transition.to.runtimeType} event=${transition.event.runtimeType}',
          tag: 'contest.state',
          fields: _transitionFields(transition.to),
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

WaitingSubmitCall _abandonedRound(AbandonQso event) {
  return WaitingSubmitCall(
    currentCallAnswer: event.nextCallAnswer,
    currentExchangeAnswer: event.nextExchangeAnswer,
    pileupCallsigns: event.pileupCallsigns,
    pileupExchanges: event.pileupExchanges,
    pileupAccents: event.pileupAccents,
  );
}

/// F8 (`NO COPY`) round change: symmetric with [_abandonedRound], but driven by
/// the `NoCopy` event so the transition log records the different reason.
WaitingSubmitCall _noCopyRound(NoCopy event) {
  return WaitingSubmitCall(
    currentCallAnswer: event.nextCallAnswer,
    currentExchangeAnswer: event.nextExchangeAnswer,
    pileupCallsigns: event.pileupCallsigns,
    pileupExchanges: event.pileupExchanges,
    pileupAccents: event.pileupAccents,
  );
}

/// Matches [submit] against the narrowed ambiguous subset first (when active)
/// so silent callers cannot re-introduce ambiguity, falling back to the full
/// switchable pile-up when the operator targets a caller outside the subset.
PileupMatchResult _matchWaitingCallsign(
  WaitingSubmitCall state,
  String submit,
) {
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

String? _resolveRepeatAccent(
  HeRepeatCorrectCallAnswer state,
  String targetCall,
) {
  return state.pileupAccents[targetCall] ??
      (targetCall == state.currentCallAnswer ? state.accentDir : null);
}

/// Copy carried into the transition log so a stuck round can be diagnosed
/// without reproducing it: what was asked, what was submitted, and whose
/// callsign was being announced.
Map<String, Object?> _transitionFields(SingleCallRunState value) {
  return switch (value) {
    WaitingSubmitCall state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'pileupCallsigns': state.pileupCallsigns,
    },
    ReportMyExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'isOperateInput': state.isOperateInput,
    },
    WaitingSubmitMyExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'isOperateInput': state.isOperateInput,
    },
    HeAskForExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'isPlayMyCall': state.isPlayMyCall,
    },
    HeRepeatCorrectCallAnswer state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
    },
    QsoEnd state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'submitExchange': state.submitExchange,
    },
    SpListeningCq state => {'call': state.currentCallAnswer},
    SpWaitingHisExchange state => {'call': state.currentCallAnswer},
    SpQsoEnd state => {'call': state.currentCallAnswer},
  };
}

AudioPlayType _calcuateSingleCallAudioPlayType(
  String submitCall,
  String answerCall,
  String answerExchange,
) {
  if (answerCall == submitCall) {
    return PlayExchange(exchange: answerExchange, isMe: false);
  }

  if (shouldRepeatCallsign(answer: answerCall, submit: submitCall)) {
    return PlayCallExchange(
      call: answerCall,
      exchange: answerExchange,
      isMe: false,
    );
  }

  // Even when the operator copied the call wildly wrong, the exchange phase
  // must still be audible: replay his callsign and serial rather than silence.
  return PlayCallExchange(
    call: answerCall,
    exchange: answerExchange,
    isMe: false,
  );
}
