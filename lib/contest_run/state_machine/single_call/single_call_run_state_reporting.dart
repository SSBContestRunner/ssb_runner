part of 'single_call_run_state.dart';

/// The callsign is agreed and he is asking for our serial (`NR?`).
class HeAskingMyExchange extends SingleCallRunState {
  new({
    required this.copied,
    required this.lastSentCall,
    required this.isPlayMyCall,
    this.accentDir,
  });

  /// What the operator has copied so far.
  final QsoPair copied;

  /// The callsign the operator already agreed on with him.
  final String lastSentCall;

  /// Whether the repeat request is preceded by our callsign.
  final bool isPlayMyCall;
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
}

/// We are transmitting our report. Nothing interrupts it unless the operator
/// changes the callsign and submits again.
class SendingMyReport extends SingleCallRunState {
  new({
    required this.copied,
    required this.draft,
    required this.returnState,
    this.accentDir,
  });

  /// What the operator has copied so far.
  final QsoPair copied;

  /// The report being transmitted.
  final MyReportDraft draft;

  /// The stable phase to return to on Esc, saved before the report started.
  final SingleCallRunState returnState;
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
  String get submitCall => draft.submitCall;
  String get myExchange => draft.myExchange;
  bool get includeCall => draft.includeCall;
  QsoFocusTarget? get focusOnComplete => draft.focusOnComplete;
}

/// We sent the report; he is repeating his serial and the operator copies it.
class WaitingHisExchange extends SingleCallRunState {
  new({required this.copied, required this.lastSentCall, this.accentDir});

  /// What the operator has copied so far.
  final QsoPair copied;

  /// Callsign actually transmitted last; the baseline for a dirty-call resend.
  final String lastSentCall;
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
}

/// Sign-off: the QSO is committed, `TU QRZ` is playing, then the next call.
class SigningOff extends SingleCallRunState {
  new({
    required this.copied,
    required this.submission,
    this.correctedCall,
    this.accentDir,
  });

  /// What the operator has copied so far.
  final QsoPair copied;

  /// What we transmitted for this QSO.
  final QsoPair submission;

  /// Callsign the operator fixed while copying the exchange, announced before
  /// signing off. Null when the first submission already stood.
  final String? correctedCall;

  /// Accent actually spoken by [currentCallAnswer] during this round, saved
  /// with the QSO so later voice replay matches what the operator heard.
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
  String get submitCall => submission.call;
  String get submitExchange => submission.exchange;
}
