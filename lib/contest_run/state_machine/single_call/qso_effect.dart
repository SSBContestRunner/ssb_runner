import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';

part 'qso_effect_playback.dart';
part 'qso_effect_round.dart';
part 'qso_effect_spec.dart';

/// One declarative side effect produced by a state transition.
///
/// `EffectRunner` is the only place that turns these into audio, focus changes,
/// timers or database writes; nothing else may touch those APIs directly.
sealed class QsoEffect;
