import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// Streams every accepted transition into the `contest.state` log and forwards
/// it to the coordinator.
void registerQsoTransitionLog(
  QsoStateBuilder builder,
  QsoTransitionListener transitionListener,
) {
  builder.onTransition((transition) {
    if (transition
        is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      _logAccepted(transition);
    } else {
      log.warn(
        'dropped: no handler for ${transition.event.runtimeType} in '
        '${transition.from.runtimeType}',
        tag: 'contest.state',
      );
    }
    transitionListener(transition);
  });
}

void _logAccepted(
  TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>> transition,
) {
  log.info(
    'onTransition: from=${transition.from.runtimeType} '
    'to=${transition.to.runtimeType} '
    'event=${transition.event.runtimeType}',
    tag: 'contest.state',
    fields: {
      ..._transitionFields(transition.to),
      ..._commandFields(transition.event),
      'effects': [
        for (final effect in transition.sideEffect ?? const <QsoEffect>[])
          effect.runtimeType.toString(),
      ],
    },
  );
}

/// Diagnostic fields of the phase a transition enters.
Map<String, Object?> _transitionFields(SingleCallRunState value) {
  return _runStateFields(value) ?? _spStateFields(value);
}

Map<String, Object?>? _runStateFields(SingleCallRunState value) {
  return switch (value) {
    WaitingCallCopy state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'pileupCallsigns': state.pileupCallsigns,
    },
    HeRepeatingCall state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'lastSentCall': state.lastSentCall,
    },
    HeAskingMyExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'lastSentCall': state.lastSentCall,
      'isPlayMyCall': state.isPlayMyCall,
    },
    SendingMyReport state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'includeCall': state.includeCall,
      'returnState': state.returnState.runtimeType.toString(),
    },
    WaitingHisExchange state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'lastSentCall': state.lastSentCall,
    },
    SigningOff state => {
      'call': state.currentCallAnswer,
      'exchange': state.currentExchangeAnswer,
      'submitCall': state.submitCall,
      'submitExchange': state.submitExchange,
    },
    _ => null,
  };
}

Map<String, Object?> _spStateFields(SingleCallRunState value) {
  return switch (value) {
    SpListeningCq state => {'call': state.currentCallAnswer},
    SpWaitingHisExchange state => {'call': state.currentCallAnswer},
    SpSigningOff state => {'call': state.currentCallAnswer},
    _ => const <String, Object?>{},
  };
}

/// Diagnostic fields of the command a transition accepted.
Map<String, Object?> _commandFields(QsoCommand command) {
  return switch (command) {
    CmdEnter(:final input) ||
    CmdSendCallAndMyExchange(:final input) ||
    CmdSendHisCall(:final input) ||
    CmdSendMyExchange(:final input) ||
    CmdSendMyCall(:final input) ||
    CmdSendTu(
      :final input,
    ) => {'inputCall': input.call, 'inputExchange': input.exchange},
    EvtTxCompleted(:final kind, :final sentCall) => {
      'txKind': kind.name,
      'sentCall': sentCall,
    },
    _ => const <String, Object?>{},
  };
}
