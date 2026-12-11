sealed class AudioPlayType {}

class NoPlay extends AudioPlayType {}

class PlayCall extends AudioPlayType {
  final String callToPlay;
  final bool isMe;

  PlayCall({required this.callToPlay, this.isMe = false});
}

/// Pile-up playback. Contract: `calls[0]` is the target caller, played at full
/// gain as the main audio; `calls[1..]` are interferers mixed underneath.
class PlayPileup extends AudioPlayType {
  PlayPileup({required this.calls});
  final List<String> calls;
}

class PlaySearchAndPounce extends AudioPlayType {
  PlaySearchAndPounce({required this.call});
  final String call;
}

/// Keeps the raw exchange; the contest formats it for playback
/// (leading-zero width is contest specific, see StationExchangeBuilder).
class PlayExchange extends AudioPlayType {
  final String exchangeToPlay;
  final bool isMe;

  PlayExchange({required String exchange, required this.isMe})
    : exchangeToPlay = exchange;
}

class PlayCallExchange extends AudioPlayType {
  final String call;
  final String exchangeToPlay;
  final bool isMe;

  PlayCallExchange({
    required this.call,
    required String exchange,
    required this.isMe,
  }) : exchangeToPlay = exchange;
}

/// He asks for our serial (`NR?`), optionally preceded by our callsign.
/// Played with the caller's accent, so it is remote audio even though the
/// callsign inside it is ours.
class PlayNrRequest extends AudioPlayType {
  PlayNrRequest({required this.includeMyCall});
  final bool includeMyCall;
}

/// He replies with our callsign and his serial. The caller's callsign is ours,
/// so the effect runner substitutes the configured station callsign.
class PlayReplyToMyCall extends AudioPlayType {
  PlayReplyToMyCall({required this.exchange});
  final String exchange;
}

/// His `TU` at the end of a Search & Pounce QSO. No received-TU clip exists, so
/// the operator's own TU clip is reused as a received signal.
class PlayReceivedTu extends AudioPlayType {}
