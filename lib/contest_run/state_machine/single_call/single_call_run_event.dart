import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';

part 'single_call_run_event_command.dart';
part 'single_call_run_event_finish.dart';
part 'single_call_run_event_internal.dart';

/// Everything the state machine reacts to: operator commands and internal
/// completion events. Sealed so a new command cannot silently skip a state.
sealed class QsoCommand;
