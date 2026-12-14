part of 'single_call_run_state.dart';

/// Listening to the first call(s) of a question; the operator has not committed
/// to a caller yet.
class WaitingCallCopy extends SingleCallRunState {
  new({
    required this.copied,
    this.pileup = const PileupRound(),
    this.narrowedCallsigns,
  });

  /// What the operator has copied so far.
  final QsoPair copied;

  /// Every caller audible this round.
  final PileupRound pileup;

  /// Subset of callers currently repeating after an ambiguous partial copy, or
  /// null when the full pile-up is active.
  final List<String>? narrowedCallsigns;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
  List<String> get pileupCallsigns => pileup.callsigns;
  Map<String, String> get pileupExchanges => pileup.exchanges;
  Map<String, String> get pileupAccents => pileup.accents;

  /// Callers eligible to be selected by a partial/full submission.
  List<String> get switchablePileupCallsigns => pileup.switchable(copied.call);

  String exchangeFor(String callsign) =>
      pileup.exchangeFor(callsign, copied.exchange);

  /// Same round with a different narrowing: `null` restores the full pile-up,
  /// a list replays only those callers.
  WaitingCallCopy withNarrowedCallsigns(List<String>? narrowedCallsigns) {
    return WaitingCallCopy(
      copied: copied,
      pileup: pileup,
      narrowedCallsigns: narrowedCallsigns,
    );
  }
}

/// He only copies part of his callsign (or the operator asked again); the
/// callsign can still be re-read or switched to another pile-up caller.
class HeRepeatingCall extends SingleCallRunState {
  new({
    required this.copied,
    required this.lastSentCall,
    this.pileup = const PileupRound(),
    this.accentDir,
  });

  /// What the operator has copied so far.
  final QsoPair copied;

  /// The callsign actually transmitted last, i.e. the baseline a redraft is
  /// compared against.
  final String lastSentCall;

  /// Carried through so a failed re-submit can return to a pile-up state
  /// without losing the pileup.
  final PileupRound pileup;
  final String? accentDir;

  String get currentCallAnswer => copied.call;
  String get currentExchangeAnswer => copied.exchange;
  List<String> get pileupCallsigns => pileup.callsigns;
  Map<String, String> get pileupExchanges => pileup.exchanges;
  Map<String, String> get pileupAccents => pileup.accents;

  List<String> get switchablePileupCallsigns => pileup.switchable(copied.call);

  String exchangeFor(String callsign) =>
      pileup.exchangeFor(callsign, copied.exchange);
}
