import 'package:ssb_runner/contest_run/pileup_matcher.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_callsign_matching.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_transitions.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// Applies one operator submission or F5 completion to `WaitingCallCopy`.
class WaitingCallCopyFlow {
  const new({required this.definition, required this.question});

  final QsoEventDefinition definition;
  final int question;

  /// Matches a submission against the audible callers and reports to the one
  /// the operator selected.
  QsoTransitionDefinition submit(WaitingCallCopy state, QsoSubmit submit) {
    if (!submit.input.hasCall) {
      // An empty submit restores the whole group before replaying it.
      final restored = state.withNarrowedCallsigns(null);
      return definition.transitionTo(restored, [
        replayWaitingCallCopy(restored),
      ]);
    }
    final multi = isMultiCallerScene(state);
    final selection = selectWaitingCallsign(
      state,
      submit.input.call,
      multi: multi,
    );
    final match = MatchDecision(
      selection,
      _logFor(submit.action, multi: multi),
    );
    return switch (selection.match) {
      PileupMatchExact(:final callsign) ||
      PileupMatchPartial(
        :final callsign,
      ) => _report(state, submit, match, callsign),
      PileupMatchAmbiguous(:final candidates) => _repeatSubset(
        state,
        submit.input.call,
        match,
        candidates,
      ),
      PileupMatchNone() => _noMatch(state, submit, match, multi: multi),
    };
  }

  /// Matches the callsign F5 transmitted against the audible callers.
  QsoTransitionDefinition matchHisCall(WaitingCallCopy state, String sentCall) {
    final multi = isMultiCallerScene(state);
    final selection = selectWaitingCallsign(state, sentCall, multi: multi);
    final match = MatchDecision(selection, _logFor('f5', multi: multi));
    return switch (selection.match) {
      PileupMatchExact(:final callsign) => _ask(
        state,
        match,
        callsign,
        sentCall,
      ),
      PileupMatchPartial(:final callsign) => _repeat(
        state,
        match,
        callsign,
        sentCall,
      ),
      PileupMatchAmbiguous(:final candidates) => _repeatSubset(
        state,
        sentCall,
        match,
        candidates,
      ),
      PileupMatchNone() => _noMatchF5(state, sentCall, match, multi: multi),
    };
  }

  CallerMatchLog _logFor(String operation, {required bool multi}) {
    return CallerMatchLog(
      question: question,
      phase: 'waitingCallCopy',
      operation: operation,
      multi: multi,
    );
  }

  QsoTransitionDefinition _report(
    WaitingCallCopy state,
    QsoSubmit submit,
    MatchDecision match,
    String callsign,
  ) {
    final target = waitingTarget(state, callsign);
    match.record(submit.input.call, 'sendReport', target: target);
    return sendReportTo(definition, target, submit, state);
  }

  QsoTransitionDefinition _repeatSubset(
    WaitingCallCopy state,
    String input,
    MatchDecision match,
    List<String> candidates,
  ) {
    match.record(input, 'replaySubset');
    return repeatSubset(
      definition,
      state.withNarrowedCallsigns(candidates),
      candidates,
    );
  }

  QsoTransitionDefinition _noMatch(
    WaitingCallCopy state,
    QsoSubmit submit,
    MatchDecision match, {
    required bool multi,
  }) {
    if (!multi) {
      // A true single-station round keeps the original correction path.
      return sendReportTo(
        definition,
        CallerTarget(
          call: state.currentCallAnswer,
          exchange: state.currentExchangeAnswer,
          accentDir: state.pileupAccents[state.currentCallAnswer],
        ),
        submit,
        state,
      );
    }
    if (submit.action == 'enter') {
      match.record(submit.input.call, 'sendInputThenReplayAll');
      return sendUnmatchedCallThenReplay(
        definition,
        state.withNarrowedCallsigns(null),
        submit.input,
      );
    }
    match.record(submit.input.call, 'replayAll');
    return replayWholeGroupAfterPause(
      definition,
      state.withNarrowedCallsigns(null),
    );
  }

  QsoTransitionDefinition _noMatchF5(
    WaitingCallCopy state,
    String sentCall,
    MatchDecision match, {
    required bool multi,
  }) {
    if (!multi) {
      return definition.transitionTo(state, [
        replayWaitingCallCopy(state),
        UpdateRetryTimer(RetryTimerPolicy.arm),
      ]);
    }
    match.record(sentCall, 'replayAll');
    return replayWholeGroupAfterPause(
      definition,
      state.withNarrowedCallsigns(null),
    );
  }

  QsoTransitionDefinition _ask(
    WaitingCallCopy state,
    MatchDecision match,
    String callsign,
    String sentCall,
  ) {
    final target = waitingTarget(state, callsign);
    match.record(sentCall, 'askExchange', target: target);
    return askExchange(definition, target, sentCall);
  }

  QsoTransitionDefinition _repeat(
    WaitingCallCopy state,
    MatchDecision match,
    String callsign,
    String sentCall,
  ) {
    final target = waitingTarget(state, callsign);
    match.record(sentCall, 'repeatCall', target: target);
    return repeatCall(definition, target, state.pileup, sentCall);
  }
}
