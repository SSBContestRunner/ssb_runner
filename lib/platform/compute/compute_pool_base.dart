import 'dart:async';

/// A zero-argument, isolate-safe task submitted to [ComputePool].
typedef ComputeTask<R> = FutureOr<R> Function();

/// Fixed-size worker pool for CPU-bound tasks (MP3 decoding, noise-bed DSP).
abstract interface class ComputePool {
  /// Number of active worker slots currently configured for the pool.
  int get workerCount;

  /// Whether the pool has finished initialization and is ready to run tasks.
  bool get isInitialized;

  /// Warms up the worker pool. Concurrent calls share the same initialization.
  Future<void> init({int? maxWorkers});

  /// Schedules [task] on a worker and completes with its result or error.
  Future<R> execute<R>(ComputeTask<R> task);

  /// Terminates all workers and fails any pending or in-flight tasks.
  Future<void> dispose();
}

/// Computes a safe fixed worker count that never drops to zero on single-core
/// machines while leaving headroom for the UI and audio threads.
int resolveComputePoolSize({
  required int processorCount,
  int maxWorkers = 4,
}) {
  if (maxWorkers <= 1) {
    return 1;
  }
  final available = processorCount - 1;
  if (available <= 1) {
    return 1;
  }
  return available < maxWorkers ? available : maxWorkers;
}
