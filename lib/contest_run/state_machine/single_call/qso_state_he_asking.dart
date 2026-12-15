import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_common.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_transitions.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_phase_he_repeating.dart';

/// `HeAskingMyExchange`: the callsign is agreed and he is asking for our serial
/// (`NR?`).
void registerHeAskingMyExchange(QsoStateBuilder builder, int question) {
  builder.state(HeAskingMyExchange, (definition) {
    registerQsoCommon(definition);
    _registerAskingSubmits(definition);
    _registerAskingPlayback(definition);
    _registerAskingCompletion(definition, question);
  });
}

/// Every submit sends our report, either to the corrected or the agreed call.
void _registerAskingSubmits(QsoEventDefinition definition) {
  definition.on(CmdEnter, (state, event) {
    final stateVal = state as HeAskingMyExchange;
    final command = event as CmdEnter;
    final dirty = command.input.isCallDirty(stateVal.lastSentCall);
    return reportTransition(
      definition,
      _askingTarget(stateVal),
      MyReportDraft(
        submitCall: dirty ? command.input.call : stateVal.lastSentCall,
        myExchange: command.myExchange,
        includeCall: dirty,
        focusOnComplete: QsoFocusTarget.exchange,
      ),
      stateVal,
    );
  });
  definition.on(CmdSendCallAndMyExchange, (state, event) {
    final stateVal = state as HeAskingMyExchange;
    final command = event as CmdSendCallAndMyExchange;
    final includeCall = command.input.hasCall;
    return reportTransition(
      definition,
      _askingTarget(stateVal),
      MyReportDraft(
        submitCall: includeCall ? command.input.call : stateVal.lastSentCall,
        myExchange: command.myExchange,
        includeCall: includeCall,
      ),
      stateVal,
    );
  });
  definition.on(CmdSendHisCall, (state, event) {
    return sendHisCallTransition(definition, state, event as CmdSendHisCall);
  });
  definition.on(CmdSendMyExchange, (state, event) {
    final stateVal = state as HeAskingMyExchange;
    return reportTransition(
      definition,
      _askingTarget(stateVal),
      MyReportDraft(
        submitCall: stateVal.lastSentCall,
        myExchange: (event as CmdSendMyExchange).myExchange,
        includeCall: false,
      ),
      stateVal,
    );
  });
}

CallerTarget _askingTarget(HeAskingMyExchange state) => CallerTarget(
  call: state.currentCallAnswer,
  exchange: state.currentExchangeAnswer,
  accentDir: state.accentDir,
);

/// AGN and the listening timeout repeat the `NR?` request.
void _registerAskingPlayback(QsoEventDefinition definition) {
  definition.on(CmdAgain, (state, event) {
    final stateVal = state as HeAskingMyExchange;
    return definition.transitionTo(stateVal, [
      PlayMyAudio(spec: MyAgn()),
      _nrRequest(stateVal),
    ]);
  });
  definition.on(EvtIdleTimeout, (state, event) {
    return definition.transitionTo(state, [
      _nrRequest(state as HeAskingMyExchange, resetStream: true),
    ]);
  });
}

/// The `NR?` clip, optionally read with our callsign in front of it.
PlayRemoteAudio _nrRequest(
  HeAskingMyExchange state, {
  bool resetStream = false,
}) {
  return PlayRemoteAudio(
    playType: PlayNrRequest(includeMyCall: true),
    voice: RemoteVoice(
      targetCall: state.currentCallAnswer,
      accentDir: state.accentDir,
    ),
    resetStream: resetStream,
  );
}

/// A completed F5 either replays the request or falls back into the repeat
/// phase, which owns the callsign matching.
void _registerAskingCompletion(QsoEventDefinition definition, int question) {
  definition.on(EvtTxCompleted, (state, event) {
    final stateVal = state as HeAskingMyExchange;
    final sentCall = hisCallSent(event as EvtTxCompleted);
    if (sentCall == null) {
      return definition.transitionTo(stateVal, const <QsoEffect>[]);
    }
    if (sentCall == stateVal.lastSentCall) {
      return definition.transitionTo(stateVal, [
        _nrRequest(stateVal, resetStream: true),
      ]);
    }
    return HeRepeatingCallFlow(
      definition: definition,
      question: question,
    ).matchHisCall(
      HeRepeatingCall(
        copied: stateVal.copied,
        lastSentCall: stateVal.lastSentCall,
        accentDir: stateVal.accentDir,
      ),
      sentCall,
    );
  });
}
