import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// Applies one submission to `WaitingHisExchange`: either the QSO is complete
/// and signs off, or the operator is correcting the copy.
class WaitingHisExchangeFlow {
  const new({required this.definition});

  final QsoEventDefinition definition;

  /// Signs off, re-reports to a corrected callsign, or lets him repeat.
  QsoTransitionDefinition submit(
    WaitingHisExchange state,
    QsoSubmit submit,
    OperationEvent operation,
  ) {
    if (submit.input.hasExchange) {
      return _withExchange(state, submit, operation);
    }
    if (submit.input.isCallDirty(state.lastSentCall)) {
      return _reportDirtyCall(state, submit);
    }
    // D2: nothing was copied and the call is unchanged — let him repeat his
    // serial silently, without transmitting our AGN.
    return definition.transitionTo(state, [
      replyEffects(state, resetStream: true),
    ]);
  }

  QsoTransitionDefinition _withExchange(
    WaitingHisExchange state,
    QsoSubmit submit,
    OperationEvent operation,
  ) {
    if (!submit.input.hasCall) {
      // P3: never log an exchange against a callsign that is not on screen.
      return definition.transitionTo(state, [
        replyEffects(state, resetStream: true),
        NotifyIgnoredShortcut(operation),
      ]);
    }
    final dirty = submit.input.isCallDirty(state.lastSentCall);
    final signOff = SigningOff(
      copied: state.copied,
      submission: QsoPair(
        call: state.lastSentCall,
        exchange: submit.input.exchange,
      ),
      correctedCall: dirty ? submit.input.call : null,
      accentDir: state.accentDir,
    );
    return definition.transitionTo(
      signOff,
      signOffEffects(signOff, marked: submit.input.marked),
    );
  }

  QsoTransitionDefinition _reportDirtyCall(
    WaitingHisExchange state,
    QsoSubmit submit,
  ) {
    final report = reportTo(
      CallerTarget(
        call: state.currentCallAnswer,
        exchange: state.currentExchangeAnswer,
        accentDir: state.accentDir,
      ),
      MyReportDraft(
        submitCall: submit.input.call,
        myExchange: submit.myExchange,
        includeCall: true,
        focusOnComplete: submit.focusOnComplete,
      ),
      state,
    );
    return definition.transitionTo(report, reportEffects(report));
  }
}
