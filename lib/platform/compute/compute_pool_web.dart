import 'dart:async';

import 'package:ssb_runner/platform/compute/compute_pool_base.dart';

/// Process-wide compute pool instance for the web platform.
final ComputePool computePool = _WebComputePool();

/// Web implementation: executes tasks directly without spawning Web Workers,
/// matching the previous synchronous web path cleanly.
class _WebComputePool implements ComputePool {
  bool _initialized = false;

  @override
  int get workerCount => 1;

  @override
  bool get isInitialized => _initialized;

  @override
  Future<void> init({int? maxWorkers}) async {
    _initialized = true;
  }

  @override
  Future<R> execute<R>(ComputeTask<R> task) => Future<R>.sync(task);

  @override
  Future<void> dispose() async {
    _initialized = false;
  }
}
