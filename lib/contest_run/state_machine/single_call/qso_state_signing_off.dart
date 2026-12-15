import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_common.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';

/// `SigningOff`: the QSO is committed, `TU QRZ` is playing, then the next call.
///
/// A committed QSO is never undone: the sign-off clip may only be stopped, so
/// F1 / F8 / Enter / `;` are reported as ignored and F3 / F4 / F6 stay silent.
void registerSigningOff(QsoStateBuilder builder) {
  builder.state(SigningOff, (definition) {
    registerQsoCommon(definition);
    _registerSignOffOverrides(definition);
  });
}

void _registerSignOffOverrides(QsoEventDefinition definition) {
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
}
