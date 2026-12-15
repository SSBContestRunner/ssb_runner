import 'package:ssb_runner/contest_run/new/contest_run_spec.dart';
import 'package:ssb_runner/contest_run/new/contest_running_manager.dart';
import 'package:ssb_runner/platform/lifecycle/widgets_lifecycle_port.dart';

/// Wires one resolved run into its live running manager.
ContestRunningManager createContestRunManager(
  ContestRunSpec spec,
  ContestEngineDeps deps,
  ContestRunCallbacks callbacks,
) => ContestRunningManager(
  spec: spec,
  deps: deps,
  callbacks: callbacks,
  lifecycle: WidgetsAppLifecyclePort(),
);
