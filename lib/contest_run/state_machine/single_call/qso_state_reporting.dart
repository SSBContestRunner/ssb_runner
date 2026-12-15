import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_common.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_phase_reporting.dart';

/// `SendingMyReport`: we are transmitting our report. Nothing interrupts it
/// unless the operator changes the callsign and submits again.
void registerSendingMyReport(QsoStateBuilder builder) {
  builder.state(SendingMyReport, (definition) {
    final flow = SendingMyReportFlow(definition: definition);
    registerQsoCommon(definition);
    _registerReportResends(definition, flow);
    _registerReportCancel(definition);
    _registerReportCompletion(definition);
    // D3: a pure-playback key must never truncate the running report.
    _registerSilentPlayback(definition);
  });
}

/// Enter / `;` resend only when the callsign actually changed.
void _registerReportResends(
  QsoEventDefinition definition,
  SendingMyReportFlow flow,
) {
  definition
    ..on(CmdEnter, (state, event) {
      final command = event as CmdEnter;
      return flow.resend(
        state as SendingMyReport,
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
      return flow.resend(
        state as SendingMyReport,
        QsoSubmit(
          input: command.input,
          myExchange: command.myExchange,
          action: 'semicolon',
        ),
      );
    });
}

/// Esc returns to the phase that was saved before the report started.
void _registerReportCancel(QsoEventDefinition definition) {
  definition.on(CmdCancel, (state, event) {
    return definition.transitionTo((state as SendingMyReport).returnState, [
      StopAudio(),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ]);
  });
}

/// A finished report starts waiting for his exchange.
void _registerReportCompletion(QsoEventDefinition definition) {
  definition.on(EvtTxCompleted, (state, event) {
    final stateVal = state as SendingMyReport;
    final completed = event as EvtTxCompleted;
    if (completed.kind != TxKind.report) {
      return definition.transitionTo(stateVal, const <QsoEffect>[]);
    }
    final sentCall = completed.sentCall ?? stateVal.submitCall;
    final waiting = WaitingHisExchange(
      copied: stateVal.copied,
      lastSentCall: sentCall,
      accentDir: stateVal.accentDir,
    );
    final focusOnComplete = stateVal.focusOnComplete;
    return definition.transitionTo(waiting, [
      replyEffects(waiting),
      // Only ESM (`Enter`) moves the caret once the report finished (D6/D8).
      // A manual key inherited through a resend keeps the operator's focus.
      if (focusOnComplete != null) MoveFocus(focusOnComplete),
      UpdateRetryTimer(RetryTimerPolicy.arm),
    ]);
  });
}

void _registerSilentPlayback(QsoEventDefinition definition) {
  for (final type in const [CmdSendTu, CmdSendMyCall, CmdWorkedBefore]) {
    definition.on(type, (state, event) {
      return definition.transitionTo(state, const <QsoEffect>[]);
    });
  }
}
