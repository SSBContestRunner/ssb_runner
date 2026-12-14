import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_effects.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// Applies a resend to `SendingMyReport`: a changed callsign restarts the
/// report, anything else leaves the running one untouched.
class SendingMyReportFlow {
  const new({required this.definition});

  final QsoEventDefinition definition;

  QsoTransitionDefinition resend(SendingMyReport state, QsoSubmit submit) {
    // D1: a changed callsign immediately interrupts the report and restarts it
    // with the new callsign, keeping the original return phase.
    if (!submit.input.isCallDirty(state.submitCall)) {
      return definition.transitionTo(state, const <QsoEffect>[]);
    }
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
        // The newest key wins: resending with Enter focuses the serial field,
        // resending with `;` never moves the caret (D6).
        focusOnComplete: submit.focusOnComplete,
      ),
      state.returnState,
    );
    return definition.transitionTo(report, reportEffects(report));
  }
}
