typedef AsyncAction = Future<void> Function();

typedef ExitCleanupErrorHandler = void Function(
  String step,
  Object error,
  StackTrace stackTrace,
);

/// Time bounds for each step of the bounded exit cleanup.
class ExitCleanupTimeouts {
  const new({
    this.deinit = const Duration(seconds: 2),
    this.workers = const Duration(milliseconds: 500),
    this.flush = const Duration(milliseconds: 1500),
  });

  /// Bound for the audio deinit.
  final Duration deinit;

  /// Bound for the compute-worker disposal.
  final Duration workers;

  /// Bound for the log flush.
  final Duration flush;
}

/// The cleanup the exit path runs, plus the sink a failing step reports to.
class ExitCleanupPlan {
  const new({
    required this.deinitAudio,
    required this.flushLogs,
    this.disposeWorkers,
    this.onError,
  });

  /// Tears the audio engine down.
  final AsyncAction deinitAudio;

  /// Flushes the buffered log to disk.
  final AsyncAction flushLogs;

  /// Disposes the compute workers, when the platform has them.
  final AsyncAction? disposeWorkers;

  /// Called once for every step that times out or throws.
  final ExitCleanupErrorHandler? onError;
}

/// Runs one exit step with a hard time bound.
///
/// Returns `true` when [action] completed before [timeout] without throwing.
/// The future never completes with an error, so the caller can always decide
/// what to do next instead of leaving the process behind.
Future<bool> runBoundedExitStep({
  required String step,
  required AsyncAction action,
  Duration timeout = const Duration(seconds: 2),
  ExitCleanupErrorHandler? onError,
}) async {
  try {
    await action().timeout(timeout);
    return true;
  } on Object catch (error, stackTrace) {
    onError?.call(step, error, stackTrace);
    return false;
  }
}

/// Runs the desktop exit cleanup with a hard time bound per step.
///
/// Each step either completes, times out, or fails; a failure is reported
/// through [ExitCleanupPlan.onError] and never stops the steps that follow.
///
/// Returns `true` when the audio deinit completed. A `false` answer means the
/// native engine may still be tearing down, so the caller must not answer the
/// platform's exit request: `ExitProcess` would run the plugin's DLL detach
/// while that teardown is still in flight.
Future<bool> runBoundedExitCleanup({
  required ExitCleanupPlan plan,
  ExitCleanupTimeouts timeouts = const ExitCleanupTimeouts(),
}) async {
  final disposed = await runBoundedExitStep(
    step: 'audio deinit',
    action: plan.deinitAudio,
    timeout: timeouts.deinit,
    onError: plan.onError,
  );

  final workers = plan.disposeWorkers;
  if (workers != null) {
    await runBoundedExitStep(
      step: 'worker dispose',
      action: workers,
      timeout: timeouts.workers,
      onError: plan.onError,
    );
  }

  await runBoundedExitStep(
    step: 'log flush',
    action: plan.flushLogs,
    timeout: timeouts.flush,
    onError: plan.onError,
  );

  return disposed;
}
