import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';

/// The audible callers of a round: their callsigns, exchanges and the voices
/// resolved for them.
class PileupRound {
  const new({
    this.callsigns = const [],
    this.exchanges = const {},
    this.accents = const {},
  });

  final List<String> callsigns;

  /// Exchange per caller in [callsigns]. Empty for single-caller rounds and
  /// legacy replays that only recorded the primary caller's exchange.
  final Map<String, String> exchanges;

  /// Resolved accent directory per caller in [callsigns], preserved so
  /// switching to a non-primary caller keeps the exact voice heard in the mix.
  final Map<String, String> accents;

  bool get isEmpty => callsigns.isEmpty;

  /// Callers eligible to be selected by a partial/full submission. A caller is
  /// selectable if it is the primary target or carries its own exchange.
  List<String> switchable(String primary) {
    if (callsigns.isEmpty) {
      return [primary];
    }
    return [
      for (final call in callsigns)
        if (call == primary || exchanges.containsKey(call)) call,
    ];
  }

  String exchangeFor(String callsign, String fallback) =>
      exchanges[callsign] ?? fallback;
}

/// Our report as it is being transmitted: the callsign sent, the exchange sent
/// and whether the callsign is transmitted at all, plus where the caret goes
/// once the clip finished.
class MyReportDraft {
  const new({
    required this.submitCall,
    required this.myExchange,
    required this.includeCall,
    this.focusOnComplete,
  });

  /// The callsign currently being transmitted.
  final String submitCall;
  final String myExchange;

  /// Whether the transmission reads the callsign before the report. False when
  /// he already agreed on it.
  final bool includeCall;

  /// Where the caret should move once the report finishes transmitting.
  ///
  /// Only ESM (`Enter`) sets this to [QsoFocusTarget.exchange]; manual keys
  /// (`;`, `F2`) leave it null so they never steal focus from the operator.
  final QsoFocusTarget? focusOnComplete;
}
