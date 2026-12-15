part of 'single_call_run_event.dart';

/// F12 — clear the input fields only.
class CmdWipe extends QsoCommand;

/// F3 — `TU QRZ`, or a sign-off when both fields are filled.
class CmdSendTu extends QsoCommand {
  new({required this.input, required this.myExchange});

  final InputSnapshot input;
  final String myExchange;
}

/// F4 — our callsign.
class CmdSendMyCall extends QsoCommand {
  new({required this.input});

  final InputSnapshot input;
}

/// F6 — `BEFORE` ("worked before").
class CmdWorkedBefore extends QsoCommand;
