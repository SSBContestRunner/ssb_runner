part of 'qso_effect.dart';

/// Who a remote clip is spoken for: the caller, its resolved accent and the
/// per-caller accents of the whole round.
class RemoteVoice {
  const new({
    required this.targetCall,
    this.accentDir,
    this.pileupAccents = const {},
  });

  final String targetCall;
  final String? accentDir;

  /// Accent per caller resolved for this round, so a replay reuses the exact
  /// voices the operator heard.
  final Map<String, String> pileupAccents;
}

/// Transmit [spec]. Playback always replaces the current stream.
///
/// When [onComplete] is set it is dispatched back to the coordinator once the
/// audio finished *and* the transaction generation still matches, so a stopped
/// or superseded transmission can never advance the round.
class PlayMyAudio extends QsoEffect {
  new({required this.spec, this.onComplete, this.postDelay = Duration.zero});

  final MyAudioSpec spec;
  final QsoCommand? onComplete;
  final Duration postDelay;
}

/// Play the other station, optionally replacing whatever is audible.
class PlayRemoteAudio extends QsoEffect {
  new({required this.playType, required this.voice, this.resetStream = false});

  final AudioPlayType playType;
  final RemoteVoice voice;

  /// Whether the clip replaces whatever is audible instead of queueing.
  final bool resetStream;

  String? get accentDir => voice.accentDir;
  Map<String, String> get pileupAccents => voice.pileupAccents;
}

/// Replay the round after [delay], unless the operator acts first.
///
/// A no-match submission is not our transmission, so this never fakes a
/// completion callback. The effect runner owns the single pending request and
/// invalidates it on a new selection, an input edit, AGN, Esc, a new question,
/// pause or dispose.
class DelayedRemoteAudio extends QsoEffect {
  new({required this.delay, required this.playType, required this.voice});

  final Duration delay;
  final AudioPlayType playType;
  final RemoteVoice voice;
}

/// Read the unmatched input back in our own voice, then replay the whole
/// pile-up after [replay]'s delay starts at the end of that readback.
///
/// The callsign is read straight from [input], so the speech and the snapshot
/// used for coalescing can never drift apart.
class SendUnmatchedCallThenReplay extends QsoEffect {
  new({required this.input, required this.replay});

  final InputSnapshot input;
  final DelayedRemoteAudio replay;
}

/// Stop all audio and invalidate every pending transmission completion.
class StopAudio extends QsoEffect;
