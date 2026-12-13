import 'package:ssb_runner/platform/single_instance/single_instance_state.dart';

/// Desktop and mobile builds are single-process by construction: the platform
/// owns the window, so a second instance is a second process and never a
/// second page writing the same storage. Nothing to coordinate.
void installSingleInstanceHandlers({
  required SingleInstanceShutdown shutdown,
  required SingleInstanceChallengeHandler offerChallenge,
}) {}

/// No page is waiting for this state outside the browser.
void setSingleInstanceState(SingleInstanceState state) {}
