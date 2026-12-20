import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

const _postReportPause = Duration(milliseconds: 500);

/// Short pause before a missed selection replays the whole pile-up, so the
/// operator can hear that nobody answered the fragment.
const _noMatchReplayDelay = Duration(milliseconds: 500);

AudioPlayType _waitingPlayType(WaitingCallCopy state) {
  return state.pileupCallsigns.length > 1
      ? PlayPileup(calls: state.pileupCallsigns)
      : PlayCall(callToPlay: state.currentCallAnswer);
}

/// Replays the whole round as it is currently narrowed.
PlayRemoteAudio replayWaitingCallCopy(
  WaitingCallCopy state, {
  bool resetStream = true,
}) {
  return PlayRemoteAudio(
    playType: _waitingPlayType(state),
    // Single-caller rounds carry their locked accent directly; pile-up rounds
    // read it from `pileupAccents` and ignore this field.
    voice: RemoteVoice(
      targetCall: state.currentCallAnswer,
      accentDir: state.pileupAccents[state.currentCallAnswer],
      pileupAccents: state.pileupAccents,
    ),
    resetStream: resetStream,
  );
}

/// Replays the whole round after the short pause a missed selection earns.
DelayedRemoteAudio delayedReplayWaitingCallCopy(WaitingCallCopy state) {
  return DelayedRemoteAudio(
    delay: _noMatchReplayDelay,
    playType: _waitingPlayType(state),
    voice: RemoteVoice(
      targetCall: state.currentCallAnswer,
      accentDir: state.pileupAccents[state.currentCallAnswer],
      pileupAccents: state.pileupAccents,
    ),
  );
}

/// His reply, addressed either to his callsign plus our serial or to our
/// serial alone once the callsign is agreed.
PlayRemoteAudio replyEffects(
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
    voice: RemoteVoice(
      targetCall: state.currentCallAnswer,
      accentDir: state.accentDir,
    ),
    resetStream: resetStream,
  );
}

/// The callsign the operator copied (F5), with its completion routed back.
List<QsoEffect> sendHisCallEffects(String call) {
  return [
    PlayMyAudio(
      spec: MyHisCall(call: call),
      onComplete: EvtTxCompleted(kind: TxKind.hisCall, sentCall: call),
    ),
  ];
}

/// Our report, which cancels the listening timeout while it plays.
List<QsoEffect> reportEffects(SendingMyReport state) {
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

/// Signing off is immediate: enqueue `TU QRZ` (~1 ms), clear both fields,
/// write the QSO and start the next question right away. Only the round
/// replacement waits for the clip to finish (or for Esc to stop it).
List<QsoEffect> signOffEffects(SigningOff state, {required bool marked}) {
  return [
    UpdateRetryTimer(RetryTimerPolicy.cancel),
    PlayMyAudio(spec: MyTu(correctedCall: state.correctedCall)),
    ClearInput(),
    CommitQso(
      correct: QsoPair(
        call: state.currentCallAnswer,
        exchange: state.currentExchangeAnswer,
      ),
      submitted: QsoPair(
        call: state.correctedCall ?? state.submitCall,
        exchange: state.submitExchange,
      ),
      accentDir: state.accentDir,
      marked: marked,
    ),
    AdvanceAfterSignOff(workedCallsign: state.currentCallAnswer),
  ];
}

/// Drops the round without logging it and fetches the next question.
List<QsoEffect> abandonEffects(SingleCallRunState state, AbandonReason reason) {
  return [
    UpdateRetryTimer(RetryTimerPolicy.cancel),
    PlayMyAudio(spec: reason == AbandonReason.cq ? MyCq() : MyNoCopy()),
    AbandonAndFetchNext(reason: reason, abandonedState: state),
  ];
}

/// Enters the report phase addressed to [target], with its playback effects.
QsoTransitionDefinition reportTransition(
  QsoEventDefinition definition,
  CallerTarget target,
  MyReportDraft draft,
  SingleCallRunState returnState,
) {
  final report = reportTo(target, draft, returnState);
  return definition.transitionTo(report, reportEffects(report));
}

/// The report phase addressed to [target].
SendingMyReport reportTo(
  CallerTarget target,
  MyReportDraft draft,
  SingleCallRunState returnState,
) => SendingMyReport(
  copied: QsoPair(call: target.call, exchange: target.exchange),
  draft: draft,
  returnState: returnState,
  accentDir: target.accentDir,
);

/// Effects that enter [state] when it is created outside a transition, i.e. as
/// the very first question of a run.
List<QsoEffect> initialEffectsFor(SingleCallRunState state) {
  return switch (state) {
    WaitingCallCopy s => [
      replayWaitingCallCopy(s),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ],
    SpListeningCq s => [
      PlayRemoteAudio(
        playType: PlaySearchAndPounce(call: s.currentCallAnswer),
        voice: RemoteVoice(
          targetCall: s.currentCallAnswer,
          accentDir: s.accentDir,
        ),
        resetStream: true,
      ),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ],
    _ => const <QsoEffect>[],
  };
}
