import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';

part 'single_call_run_state_reporting.dart';
part 'single_call_run_state_search_and_pounce.dart';
part 'single_call_run_state_waiting.dart';

/// The phases of one QSO. Names describe what the phase waits for, not what the
/// operator last pressed, so a state can be read without consulting the caller.
sealed class SingleCallRunState;
