part of 'single_call_run_state.dart';

// Search & Pounce drives its own state machine with a two-Enter QSO, matching
// N1MM's ESM behaviour:
//   SpListeningCq        hear "CQ <his call>"; the operator copies his callsign
//     → Enter 1, send our callsign
//   SpWaitingHisExchange he answers with our call + his serial; the operator
//                        copies the serial
//     → Enter 2, send our exchange; the QSO commits here
//   SpSigningOff         we send "Roger + our serial", he answers TU, then the
//                        next CQ follows — no third Enter

/// Listening to a station calling CQ. The operator copies his callsign, then
/// Enter pounces with our callsign.
class SpListeningCq extends SingleCallRunState {
  new({required this.copied, this.accentDir});

  /// What the operator has copied so far.
  final QsoPair copied;

  /// Accent directory for this station, resolved once when the round starts so
  /// the CQ, the answer and the QSO commit all share one voice.
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
}

/// We pounced with our callsign; he answers with our call and his serial. The
/// operator copies the serial, then Enter sends our exchange and commits.
class SpWaitingHisExchange extends SingleCallRunState {
  new({required this.copied, this.accentDir});

  /// What the operator has copied so far.
  final QsoPair copied;

  /// Carried from [SpListeningCq], so his reply keeps the same voice.
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
}

/// Signing off: we transmit our exchange, he answers TU, then the next CQ
/// follows. Entering this state is what commits the QSO.
class SpSigningOff extends SingleCallRunState {
  new({
    required this.copied,
    required this.submission,
    required this.myExchange,
    this.accentDir,
  });

  /// What the operator has copied so far.
  final QsoPair copied;

  /// Callsign and serial as copied, snapshotted on entry so a later edit cannot
  /// change what gets logged.
  final QsoPair submission;

  /// The exchange we transmit, used for the "send our exchange" playback.
  final String myExchange;

  /// Accent spoken by the station, saved with the QSO for voice replay.
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
  String get submitCall => submission.call;
  String get submitExchange => submission.exchange;
}
