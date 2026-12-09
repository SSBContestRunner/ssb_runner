import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';

/// Everything the state machine reacts to: operator commands and internal
/// completion events. Sealed so a new command cannot silently skip a state.
sealed class QsoCommand {}

// region Operator commands

class CmdEnter extends QsoCommand {
  CmdEnter({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// `;` — his call followed by our serial.
class CmdSendCallAndMyExchange extends QsoCommand {
  CmdSendCallAndMyExchange({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// F5 — transmit the callsign the operator copied.
class CmdSendHisCall extends QsoCommand {
  CmdSendHisCall({required this.input});

  final InputSnapshot input;
}

/// F2 — transmit our serial.
class CmdSendMyExchange extends QsoCommand {
  CmdSendMyExchange({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// F7 — ask him to repeat.
class CmdAgain extends QsoCommand {}

/// F1 — skip the whole question.
class CmdCq extends QsoCommand {}

/// F8 — nothing was copied.
class CmdNoCopy extends QsoCommand {}

/// Esc — stop transmitting, keep the phase.
class CmdCancel extends QsoCommand {}

/// F12 — clear the input fields only.
class CmdWipe extends QsoCommand {}

/// F3 — `TU QRZ`, or a sign-off when both fields are filled.
class CmdSendTu extends QsoCommand {
  CmdSendTu({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// F4 — our callsign.
class CmdSendMyCall extends QsoCommand {
  CmdSendMyCall({required this.input});

  final InputSnapshot input;
}

/// F6 — `BEFORE` ("worked before").
class CmdWorkedBefore extends QsoCommand {}

// endregion

// region Internal completion events

/// Our transmission finished (or the sign-off clip did).
class EvtTxCompleted extends QsoCommand {
  EvtTxCompleted({required this.kind, this.sentCall});

  final TxKind kind;

  /// Callsign actually transmitted, so a delayed completion can never be
  /// applied to a draft the operator edited in the meantime.
  final String? sentCall;
}

/// The 10 s listening timeout elapsed without any operator input.
class EvtIdleTimeout extends QsoCommand {}

/// A replacement question is ready; every active state rolls into it.
class EvtRoundReplaced extends QsoCommand {
  EvtRoundReplaced({
    required this.nextAnswer,
    required this.pileupAccents,
    required this.reason,
  });

  final ContestAnswer nextAnswer;
  final Map<String, String> pileupAccents;
  final RoundReplaceReason reason;
}

// endregion
