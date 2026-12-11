sealed class AudioPlayType;

class NoPlay extends AudioPlayType;

class PlayCall extends AudioPlayType {
  new({required this.callToPlay, this.isMe = false});

  final String callToPlay;
  final bool isMe;
}

/// Pile-up playback. Contract: `calls[0]` is the target caller, played at full
/// gain as the main audio; `calls[1..]` are interferers mixed underneath.
class PlayPileup extends AudioPlayType {
  new({required this.calls});
  final List<String> calls;
}

class PlaySearchAndPounce extends AudioPlayType {
  new({required this.call});
  final String call;
}

/// Keeps the raw exchange; the contest formats it for playback
/// (leading-zero width is contest specific, see StationExchangeBuilder).
class PlayExchange extends AudioPlayType {
  new({required String exchange, required this.isMe})
    : exchangeToPlay = exchange;

  final String exchangeToPlay;
  final bool isMe;
}

class PlayCallExchange extends AudioPlayType {
  new({required this.call, required String exchange, required this.isMe})
    : exchangeToPlay = exchange;

  final String call;
  final String exchangeToPlay;
  final bool isMe;
}

/// He asks for our serial (`NR?`), optionally preceded by our callsign.
/// Played with the caller's accent, so it is remote audio even though the
/// callsign inside it is ours.
class PlayNrRequest extends AudioPlayType {
  new({required this.includeMyCall});
  final bool includeMyCall;
}

/// He replies with our callsign and his serial. The caller's callsign is ours,
/// so the effect runner substitutes the configured station callsign.
class PlayReplyToMyCall extends AudioPlayType {
  new({required this.exchange});
  final String exchange;
}

/// His `TU` at the end of a Search & Pounce QSO. No received-TU clip exists, so
/// the operator's own TU clip is reused as a received signal.
class PlayReceivedTu extends AudioPlayType;
