import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';

/// Declarative description of one of our own transmissions.
///
/// The effect runner turns a spec into a single atomic PCM buffer, so a report
/// is never assembled from queued fragments.
sealed class MyAudioSpec;

class MyCq extends MyAudioSpec;

class MyAgn extends MyAudioSpec;

class MyNoCopy extends MyAudioSpec;

/// Our own callsign (F4).
class MyCall extends MyAudioSpec;

/// `BEFORE.mp3` (F6).
class MyBefore extends MyAudioSpec;

/// The callsign the operator copied (F5).
class MyHisCall extends MyAudioSpec {
  new({required this.call});

  final String call;
}

/// `<call> + 59 + <myExchange>`: a full report addressed to [call].
class MyCallAndExchange extends MyAudioSpec {
  new({required this.call, required this.myExchange});

  final String call;
  final String myExchange;
}

/// `59 + <myExchange>`: our report when the callsign is already agreed.
class MyExchangeOnly extends MyAudioSpec {
  new({required this.myExchange});

  final String myExchange;
}

/// Sign-off: an optional corrected callsign followed by `TU QRZ`.
class MyTu extends MyAudioSpec {
  new({this.correctedCall});

  final String? correctedCall;
}

/// One declarative side effect produced by a state transition.
///
/// `EffectRunner` is the only place that turns these into audio, focus changes,
/// timers or database writes; nothing else may touch those APIs directly.
sealed class QsoEffect;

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
  new({
    required this.playType,
    required this.targetCall,
    this.accentDir,
    this.pileupAccents = const {},
    this.resetStream = false,
  });

  final AudioPlayType playType;
  final String targetCall;
  final String? accentDir;
  final Map<String, String> pileupAccents;
  final bool resetStream;
}

/// Replay the round after [delay], unless the operator acts first.
///
/// A no-match submission is not our transmission, so this never fakes a
/// completion callback. The effect runner owns the single pending request and
/// invalidates it on a new selection, an input edit, AGN, Esc, a new question,
/// pause or dispose.
class DelayedRemoteAudio extends QsoEffect {
  new({
    required this.delay,
    required this.playType,
    required this.targetCall,
    this.accentDir,
    this.pileupAccents = const {},
  });

  final Duration delay;
  final AudioPlayType playType;
  final String targetCall;
  final String? accentDir;
  final Map<String, String> pileupAccents;
}

/// Stop all audio and invalidate every pending transmission completion.
class StopAudio extends QsoEffect;

/// Move the caret to [target]. Replaces the historical `isOperateInput` flag.
class MoveFocus extends QsoEffect {
  new(this.target);

  final QsoFocusTarget target;
}

/// Clear both input fields and focus the callsign field.
class ClearInput extends QsoEffect;

/// Arm or cancel the 10 s listening timeout.
class UpdateRetryTimer extends QsoEffect {
  new(this.policy);

  final RetryTimerPolicy policy;
}

/// Immediately write the QSO to the database and update the score.
///
/// This is never cancelled by Esc or a new transmission generation, and it
/// never waits for any audio. A signed-off QSO can therefore never be lost,
/// even when the operator stops the session while the sign-off clip plays.
class CommitQso extends QsoEffect {
  new({
    required this.correctCall,
    required this.correctExchange,
    required this.submitCall,
    required this.submitExchange,
    this.accentDir,
  });

  final String correctCall;
  final String correctExchange;
  final String submitCall;
  final String submitExchange;
  final String? accentDir;
}

/// Advance to the next question after signing off:
///
/// 1. draw the next question immediately and start its pre-synthesis while the
///    sign-off audio is still playing;
/// 2. dispatch `EvtRoundReplaced(nextCall)` once that audio finished, or as soon
///    as Esc stops it early.
///
/// It is never cancelled by Esc: the QSO is already logged, so the machine must
/// always leave the sign-off state instead of parking there forever.
class AdvanceAfterSignOff extends QsoEffect {
  new({required this.workedCallsign});

  final String workedCallsign;
}

/// Drop the round without logging it, then draw a fresh question.
class AbandonAndFetchNext extends QsoEffect {
  new({required this.reason, required this.abandonedState});

  final AbandonReason reason;
  final SingleCallRunState abandonedState;
}

/// The shortcut is recognised but the current phase has nothing to do with it.
class NotifyIgnoredShortcut extends QsoEffect {
  new(this.operation);

  final OperationEvent operation;
}
