part of 'single_call_run_event.dart';

// region Operator commands

class CmdEnter extends QsoCommand {
  new({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// `;` — his call followed by our serial.
class CmdSendCallAndMyExchange extends QsoCommand {
  new({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// F5 — transmit the callsign the operator copied.
class CmdSendHisCall extends QsoCommand {
  new({required this.input});

  final InputSnapshot input;
}

/// F2 — transmit our serial.
class CmdSendMyExchange extends QsoCommand {
  new({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// F7 — ask him to repeat.
class CmdAgain extends QsoCommand;

/// F1 — skip the whole question.
class CmdCq extends QsoCommand;

/// F8 — nothing was copied.
class CmdNoCopy extends QsoCommand;

/// Esc — stop transmitting, keep the phase.
class CmdCancel extends QsoCommand;
