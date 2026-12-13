import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';

/// The phases of one QSO. Names describe what the phase waits for, not what the
/// operator last pressed, so a state can be read without consulting the caller.
sealed class SingleCallRunState;

/// Listening to the first call(s) of a question; the operator has not committed
/// to a caller yet.
class WaitingCallCopy extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    this.pileupCallsigns = const [],
    this.pileupExchanges = const {},
    this.pileupAccents = const {},
    this.narrowedCallsigns,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;
  final List<String> pileupCallsigns;

  /// Exchange per caller in [pileupCallsigns]. Empty for single-caller rounds
  /// and legacy replays that only recorded the primary caller's exchange.
  final Map<String, String> pileupExchanges;

  /// Resolved accent directory per caller in [pileupCallsigns], preserved so
  /// switching to a non-primary caller keeps the exact voice heard in the mix.
  final Map<String, String> pileupAccents;

  /// Subset of callers currently repeating after an ambiguous partial copy, or
  /// null when the full pile-up is active.
  final List<String>? narrowedCallsigns;

  /// Callers eligible to be selected by a partial/full submission. A caller is
  /// selectable if it is the primary target or carries its own exchange.
  List<String> get switchablePileupCallsigns {
    if (pileupCallsigns.isEmpty) {
      return [currentCallAnswer];
    }
    return [
      for (final call in pileupCallsigns)
        if (call == currentCallAnswer || pileupExchanges.containsKey(call))
          call,
    ];
  }

  String exchangeFor(String callsign) =>
      pileupExchanges[callsign] ?? currentExchangeAnswer;

  /// Same round with a different narrowing: `null` restores the full pile-up,
  /// a list replays only those callers.
  WaitingCallCopy withNarrowedCallsigns(List<String>? narrowedCallsigns) {
    return WaitingCallCopy(
      currentCallAnswer: currentCallAnswer,
      currentExchangeAnswer: currentExchangeAnswer,
      pileupCallsigns: pileupCallsigns,
      pileupExchanges: pileupExchanges,
      pileupAccents: pileupAccents,
      narrowedCallsigns: narrowedCallsigns,
    );
  }
}

/// He only copies part of his callsign (or the operator asked again); the
/// callsign can still be re-read or switched to another pile-up caller.
class HeRepeatingCall extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.lastSentCall,
    this.pileupCallsigns = const [],
    this.pileupExchanges = const {},
    this.pileupAccents = const {},
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// The callsign actually transmitted last, i.e. the baseline a redraft is
  /// compared against.
  final String lastSentCall;

  /// Carried through so a failed re-submit can return to a pile-up state
  /// without losing the pileup.
  final List<String> pileupCallsigns;
  final Map<String, String> pileupExchanges;
  final Map<String, String> pileupAccents;
  final String? accentDir;

  List<String> get switchablePileupCallsigns {
    if (pileupCallsigns.isEmpty) {
      return [currentCallAnswer];
    }
    return [
      for (final call in pileupCallsigns)
        if (call == currentCallAnswer || pileupExchanges.containsKey(call))
          call,
    ];
  }

  String exchangeFor(String callsign) =>
      pileupExchanges[callsign] ?? currentExchangeAnswer;
}

/// The callsign is agreed and he is asking for our serial (`NR?`).
class HeAskingMyExchange extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.lastSentCall,
    required this.isPlayMyCall,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// The callsign the operator already agreed on with him.
  final String lastSentCall;

  /// Whether the repeat request is preceded by our callsign.
  final bool isPlayMyCall;
  final String? accentDir;
}

/// We are transmitting our report. Nothing interrupts it unless the operator
/// changes the callsign and submits again.
class SendingMyReport extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    required this.myExchange,
    required this.includeCall,
    required this.returnState,
    this.accentDir,
    this.focusOnComplete,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// The callsign currently being transmitted.
  final String submitCall;
  final String myExchange;

  /// Whether the transmission reads the callsign before the report. False when
  /// he already agreed on it.
  final bool includeCall;

  /// The stable phase to return to on Esc, saved before the report started.
  final SingleCallRunState returnState;
  final String? accentDir;

  /// Where the caret should move once the report finishes transmitting.
  ///
  /// Only ESM (`Enter`) sets this to [QsoFocusTarget.exchange]; manual keys
  /// (`;`, `F2`) leave it null so they never steal focus from the operator.
  final QsoFocusTarget? focusOnComplete;
}

/// We sent the report; he is repeating his serial and the operator copies it.
class WaitingHisExchange extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.lastSentCall,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// Callsign actually transmitted last; the baseline for a dirty-call resend.
  final String lastSentCall;
  final String? accentDir;
}

/// Sign-off: the QSO is committed, `TU QRZ` is playing, then the next call.
class SigningOff extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    required this.submitExchange,
    this.correctedCall,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  final String submitCall;
  final String submitExchange;

  /// Callsign the operator fixed while copying the exchange, announced before
  /// signing off. Null when the first submission already stood.
  final String? correctedCall;

  /// Accent actually spoken by [currentCallAnswer] during this round, saved
  /// with the QSO so later voice replay matches what the operator heard.
  final String? accentDir;
}

// region Search & Pounce states
//
// S&P drives its own state machine with a two-Enter QSO, matching N1MM's ESM
// behaviour:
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
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// Accent directory for this station, resolved once when the round starts so
  /// the CQ, the answer and the QSO commit all share one voice.
  final String? accentDir;
}

/// We pounced with our callsign; he answers with our call and his serial. The
/// operator copies the serial, then Enter sends our exchange and commits.
class SpWaitingHisExchange extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// Carried from [SpListeningCq], so his reply keeps the same voice.
  final String? accentDir;
}

/// Signing off: we transmit our exchange, he answers TU, then the next CQ
/// follows. Entering this state is what commits the QSO.
class SpSigningOff extends SingleCallRunState {
  new({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    required this.submitExchange,
    required this.myExchange,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// Callsign as copied, snapshotted on entry so a later edit cannot change
  /// what gets logged.
  final String submitCall;

  /// His serial as copied, snapshotted on entry.
  final String submitExchange;

  /// The exchange we transmit, used for the "send our exchange" playback.
  final String myExchange;

  /// Accent spoken by the station, saved with the QSO for voice replay.
  final String? accentDir;
}
// endregion
