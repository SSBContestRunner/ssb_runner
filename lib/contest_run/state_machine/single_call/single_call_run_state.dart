import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';

sealed class SingleCallRunState {}

class WaitingSubmitCall extends SingleCallRunState {
  WaitingSubmitCall({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    this.pileupCallsigns = const [],
    this.pileupExchanges = const {},
    this.pileupAccents = const {},
    this.narrowedCallsigns,
    AudioPlayType? audioPlayType,
  }) : audioPlayType =
           audioPlayType ??
           (pileupCallsigns.length > 1
               ? PlayPileup(calls: pileupCallsigns)
               : PlayCall(callToPlay: currentCallAnswer));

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
  final AudioPlayType audioPlayType;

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

  // copy with
  WaitingSubmitCall copyWith({
    String? currentCallAnswer,
    String? currentExchangeAnswer,
    List<String>? pileupCallsigns,
    Map<String, String>? pileupExchanges,
    Map<String, String>? pileupAccents,
    List<String>? narrowedCallsigns,
    AudioPlayType? audioPlayType,
  }) {
    return WaitingSubmitCall(
      currentCallAnswer: currentCallAnswer ?? this.currentCallAnswer,
      currentExchangeAnswer:
          currentExchangeAnswer ?? this.currentExchangeAnswer,
      pileupCallsigns: pileupCallsigns ?? this.pileupCallsigns,
      pileupExchanges: pileupExchanges ?? this.pileupExchanges,
      pileupAccents: pileupAccents ?? this.pileupAccents,
      narrowedCallsigns: narrowedCallsigns ?? this.narrowedCallsigns,
      audioPlayType: audioPlayType ?? this.audioPlayType,
    );
  }
}

class ReportMyExchange extends SingleCallRunState {
  ReportMyExchange({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    required this.myExchange,
    required this.audioPlayType,
    required this.isOperateInput,
    this.accentDir,
  });
  final String currentCallAnswer;
  final String currentExchangeAnswer;
  final String submitCall;
  final String myExchange;
  final AudioPlayType audioPlayType;
  final bool isOperateInput;

  /// Voice accent locked in from the pile-up mix for [currentCallAnswer], or
  /// null to resolve fresh from DXCC.
  final String? accentDir;
}

class WaitingSubmitMyExchange extends SingleCallRunState {
  WaitingSubmitMyExchange({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    required this.audioPlayType,
    required this.isOperateInput,
    this.accentDir,
  });
  final String currentCallAnswer;
  final String currentExchangeAnswer;

  final String submitCall;
  final AudioPlayType audioPlayType;
  final bool isOperateInput;
  final String? accentDir;

  WaitingSubmitMyExchange copyWith({
    String? currentCallAnswer,
    String? currentExchangeAnswer,
    String? submitCall,
    AudioPlayType? audioPlayType,
    bool? isOperateInput,
    String? accentDir,
  }) {
    return WaitingSubmitMyExchange(
      currentCallAnswer: currentCallAnswer ?? this.currentCallAnswer,
      currentExchangeAnswer:
          currentExchangeAnswer ?? this.currentExchangeAnswer,
      submitCall: submitCall ?? this.submitCall,
      audioPlayType: audioPlayType ?? this.audioPlayType,
      isOperateInput: isOperateInput ?? this.isOperateInput,
      accentDir: accentDir ?? this.accentDir,
    );
  }
}

class QsoEnd extends SingleCallRunState {
  QsoEnd({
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

class HeAskForExchange extends SingleCallRunState {
  HeAskForExchange({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    required this.isPlayMyCall,
    this.accentDir,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  final String submitCall;
  final bool isPlayMyCall;
  final String? accentDir;

  HeAskForExchange copyWith({
    String? currentCallAnswer,
    String? currentExchangeAnswer,
    String? submitCall,
    bool? isPlayMyCall,
    String? accentDir,
  }) {
    return HeAskForExchange(
      currentCallAnswer: currentCallAnswer ?? this.currentCallAnswer,
      currentExchangeAnswer:
          currentExchangeAnswer ?? this.currentExchangeAnswer,
      submitCall: submitCall ?? this.submitCall,
      isPlayMyCall: isPlayMyCall ?? this.isPlayMyCall,
      accentDir: accentDir ?? this.accentDir,
    );
  }
}

class HeRepeatCorrectCallAnswer extends SingleCallRunState {
  HeRepeatCorrectCallAnswer({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.submitCall,
    this.pileupCallsigns = const [],
    this.pileupExchanges = const {},
    this.pileupAccents = const {},
    this.accentDir,
  }) {
    audioPlayType = PlayCall(callToPlay: currentCallAnswer);
  }

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  final String submitCall;

  /// Carried through so a failed re-submit can return to a pileup state
  /// without losing the pileup.
  final List<String> pileupCallsigns;
  final Map<String, String> pileupExchanges;
  final Map<String, String> pileupAccents;
  final String? accentDir;
  late final AudioPlayType audioPlayType;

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

// region Search & Pounce states
//
// S&P drives its own state machine (see search_and_pounce_run_state_machine.dart)
// with a two-Enter QSO, matching N1MM's ESM behaviour:
//   SpListeningCq        hear "CQ <his call>"; the operator copies his callsign
//     → Enter 1, send our callsign
//   SpWaitingHisExchange he answers with our call + his serial; the operator
//                        copies the serial
//     → Enter 2, send our exchange; the QSO commits here
//   SpQsoEnd             we send "Roger + our serial", he answers TU, then the
//                        next CQ follows — no third Enter

/// Listening to a station calling CQ. The operator copies his callsign, then
/// Enter pounces with our callsign.
class SpListeningCq extends SingleCallRunState {
  SpListeningCq({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;
}

/// We pounced with our callsign; he answers with our call and his serial. The
/// operator copies the serial, then Enter sends our exchange and commits.
class SpWaitingHisExchange extends SingleCallRunState {
  SpWaitingHisExchange({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;
}

/// Signing off: we transmit our exchange, he answers TU, then the next CQ
/// follows. Entering this state is what commits the QSO.
class SpQsoEnd extends SingleCallRunState {
  SpQsoEnd({
    required this.currentCallAnswer,
    required this.currentExchangeAnswer,
    required this.myExchange,
  });

  final String currentCallAnswer;
  final String currentExchangeAnswer;

  /// The exchange we transmit, used for the "send our exchange" playback.
  final String myExchange;
}
// endregion
