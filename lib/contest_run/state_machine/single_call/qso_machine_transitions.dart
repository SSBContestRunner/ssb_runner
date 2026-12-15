import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// Sends our report to the caller the operator just copied.
QsoTransitionDefinition sendReportTo(
  QsoEventDefinition definition,
  CallerTarget target,
  QsoSubmit submit,
  SingleCallRunState returnState,
) {
  final report = reportTo(
    target,
    MyReportDraft(
      submitCall: submit.input.call,
      myExchange: submit.myExchange,
      includeCall: true,
      focusOnComplete: submit.focusOnComplete,
    ),
    returnState,
  );
  return definition.transitionTo(report, reportEffects(report));
}

/// Asks the uniquely matched caller for our serial (`NR?`).
QsoTransitionDefinition askExchange(
  QsoEventDefinition definition,
  CallerTarget target,
  String sentCall,
) {
  final ask = HeAskingMyExchange(
    copied: QsoPair(call: target.call, exchange: target.exchange),
    lastSentCall: sentCall,
    isPlayMyCall: false,
    accentDir: target.accentDir,
  );
  return definition.transitionTo(ask, [
    PlayRemoteAudio(
      playType: PlayNrRequest(includeMyCall: false),
      voice: RemoteVoice(
        targetCall: ask.currentCallAnswer,
        accentDir: ask.accentDir,
      ),
      resetStream: true,
    ),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

/// Enters the repeat phase for the uniquely matched caller, carrying the whole
/// pile-up so a later selection can switch away again.
QsoTransitionDefinition repeatCall(
  QsoEventDefinition definition,
  CallerTarget target,
  PileupRound round,
  String sentCall,
) {
  final repeat = HeRepeatingCall(
    copied: QsoPair(call: target.call, exchange: target.exchange),
    lastSentCall: sentCall,
    pileup: round,
    accentDir: target.accentDir,
  );
  return definition.transitionTo(repeat, [
    PlayRemoteAudio(
      playType: PlayCall(callToPlay: repeat.currentCallAnswer),
      voice: RemoteVoice(
        targetCall: repeat.currentCallAnswer,
        accentDir: repeat.accentDir,
      ),
      resetStream: true,
    ),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

/// Replays only the callers that matched an ambiguous fragment, keeping their
/// order and their locked voices.
QsoTransitionDefinition repeatSubset(
  QsoEventDefinition definition,
  WaitingCallCopy narrowed,
  List<String> candidates,
) {
  return definition.transitionTo(narrowed, [
    PlayRemoteAudio(
      playType: PlayPileup(calls: candidates),
      voice: RemoteVoice(
        targetCall: narrowed.currentCallAnswer,
        pileupAccents: narrowed.pileupAccents,
      ),
      resetStream: true,
    ),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

/// Reads the submitted call back in our own voice first; the runner starts the
/// whole-group replay timer only once that readback actually finished.
QsoTransitionDefinition sendUnmatchedCallThenReplay(
  QsoEventDefinition definition,
  WaitingCallCopy restored,
  InputSnapshot input,
) {
  return definition.transitionTo(restored, [
    SendUnmatchedCallThenReplay(
      input: input,
      replay: delayedReplayWaitingCallCopy(restored),
    ),
  ]);
}

/// Restores the whole group and replays it once the short pause has passed.
QsoTransitionDefinition replayWholeGroupAfterPause(
  QsoEventDefinition definition,
  WaitingCallCopy restored,
) {
  return definition.transitionTo(restored, [
    delayedReplayWaitingCallCopy(restored),
    UpdateRetryTimer(RetryTimerPolicy.arm),
  ]);
}

/// Replays the caller currently repeating, without leaving the repeat phase.
QsoTransitionDefinition replayRepeatingCaller(
  QsoEventDefinition definition,
  HeRepeatingCall state,
) {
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

/// F5 with nothing copied is an ignored shortcut; otherwise his callsign plays.
QsoTransitionDefinition sendHisCallTransition(
  QsoEventDefinition definition,
  SingleCallRunState state,
  CmdSendHisCall command,
) {
  if (!command.input.hasCall) {
    return definition.transitionTo(state, [
      NotifyIgnoredShortcut(OperationEvent.hisCall),
    ]);
  }
  return definition.transitionTo(state, sendHisCallEffects(command.input.call));
}

/// The same round with every caller audible again, used by retry and AGN.
WaitingCallCopy restoreRound(WaitingCallCopy state) {
  return WaitingCallCopy(copied: state.copied, pileup: state.pileup);
}

/// Rebuilds the waiting phase from the round's original primary caller so
/// leaving the repeat phase restores the whole group and every mapping.
WaitingCallCopy waitingFromRepeating(HeRepeatingCall state) {
  final primaryCall = state.pileupCallsigns.isNotEmpty
      ? state.pileupCallsigns.first
      : state.currentCallAnswer;
  return WaitingCallCopy(
    copied: QsoPair(
      call: primaryCall,
      exchange: state.exchangeFor(primaryCall),
    ),
    pileup: state.pileup,
  );
}
