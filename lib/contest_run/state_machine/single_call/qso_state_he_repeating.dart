import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_callsign_matching.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_common.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_transitions.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_phase_he_repeating.dart';

/// `HeRepeatingCall`: he only copied part of his callsign (or the operator
/// asked again); the callsign can still be re-read or switched.
void registerHeRepeatingCall(QsoStateBuilder builder, int question) {
  builder.state(HeRepeatingCall, (definition) {
    final flow = HeRepeatingCallFlow(
      definition: definition,
      question: question,
    );
    registerQsoCommon(definition);
    _registerRepeatingSubmits(definition, flow);
    _registerRepeatingPlayback(definition);
    _registerRepeatingCompletion(definition, flow);
  });
}

/// Enter / `;` route through the matcher; F2 either reports or replays him.
void _registerRepeatingSubmits(
  QsoEventDefinition definition,
  HeRepeatingCallFlow flow,
) {
  definition
    ..on(CmdEnter, (state, event) {
      final command = event as CmdEnter;
      return flow.submit(
        state as HeRepeatingCall,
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
        state as HeRepeatingCall,
        QsoSubmit(
          input: command.input,
          myExchange: command.myExchange,
          action: 'semicolon',
        ),
      );
    });
  definition.on(CmdSendHisCall, (state, event) {
    return sendHisCallTransition(definition, state, event as CmdSendHisCall);
  });
  definition.on(CmdSendMyExchange, (state, event) {
    final command = event as CmdSendMyExchange;
    return _reportOrReplay(definition, state as HeRepeatingCall, command, flow);
  });
}

/// F2 transmits the full report from the current field, but only when the
/// operator copied a callsign; in a real pile-up it goes through the matcher.
QsoTransitionDefinition _reportOrReplay(
  QsoEventDefinition definition,
  HeRepeatingCall state,
  CmdSendMyExchange command,
  HeRepeatingCallFlow flow,
) {
  if (!command.input.hasCall) {
    return definition.transitionTo(state, [
      PlayRemoteAudio(
        playType: PlayCall(callToPlay: state.currentCallAnswer),
        voice: RemoteVoice(
          targetCall: state.currentCallAnswer,
          accentDir: state.accentDir,
        ),
        resetStream: true,
      ),
    ]);
  }
  // In a real pile-up F2 shares the selection with `;`, so a partial copy can
  // never bypass the matcher and report to the current caller.
  if (isMultiCallerScene(state)) {
    return flow.submit(
      state,
      QsoSubmit(
        input: command.input,
        myExchange: command.myExchange,
        action: 'f2',
      ),
    );
  }
  return reportTransition(
    definition,
    CallerTarget(
      call: state.currentCallAnswer,
      exchange: state.currentExchangeAnswer,
      accentDir: state.accentDir,
    ),
    MyReportDraft(
      submitCall: command.input.call,
      myExchange: command.myExchange,
      includeCall: true,
    ),
    state,
  );
}

/// AGN and the listening timeout replay him without leaving the phase.
void _registerRepeatingPlayback(QsoEventDefinition definition) {
  definition.on(CmdAgain, (state, event) {
    final stateVal = state as HeRepeatingCall;
    return definition.transitionTo(stateVal, [
      PlayMyAudio(spec: MyAgn()),
      PlayRemoteAudio(
        playType: PlayCall(callToPlay: stateVal.currentCallAnswer),
        voice: RemoteVoice(
          targetCall: stateVal.currentCallAnswer,
          accentDir: stateVal.accentDir,
        ),
      ),
    ]);
  });
  definition.on(EvtIdleTimeout, (state, event) {
    final stateVal = state as HeRepeatingCall;
    return definition.transitionTo(stateVal, [
      PlayRemoteAudio(
        playType: PlayCall(callToPlay: stateVal.currentCallAnswer),
        voice: RemoteVoice(
          targetCall: stateVal.currentCallAnswer,
          accentDir: stateVal.accentDir,
        ),
        resetStream: true,
      ),
    ]);
  });
}

/// F5 completion feeds the transmitted callsign back into the matcher; a
/// completion that carries no callsign is dropped.
void _registerRepeatingCompletion(
  QsoEventDefinition definition,
  HeRepeatingCallFlow flow,
) {
  definition.on(EvtTxCompleted, (state, event) {
    final sentCall = hisCallSent(event as EvtTxCompleted);
    if (sentCall == null) {
      return definition.transitionTo(state, const <QsoEffect>[]);
    }
    return flow.matchHisCall(state as HeRepeatingCall, sentCall);
  });
}
