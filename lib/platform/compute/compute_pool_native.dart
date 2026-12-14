import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package:ssb_runner/platform/compute/compute_pool_base.dart';

part 'compute_pool_native_worker.dart';

/// Process-wide fixed isolate pool for native platforms.
final ComputePool computePool = NativeComputePool();

/// Fixed-size isolate worker pool that warms all workers up front and dispatches
/// queued tasks iteratively without recursive microtask scheduling.
class NativeComputePool implements ComputePool {
  new({int? processorCount}) : _processorCountOverride = processorCount;

  final int? _processorCountOverride;
  final List<_IsolateWorker> _workers = <_IsolateWorker>[];
  final Queue<_QueuedTask<Object?>> _queue = Queue<_QueuedTask<Object?>>();

  Future<void>? _initFuture;
  bool _initialized = false;
  bool _disposing = false;
  int _epoch = 0;

  @override
  int get workerCount => _workers.length;

  @override
  bool get isInitialized => _initialized;

  @override
  Future<void> init({int? maxWorkers}) {
    if (_initialized) {
      return Future<void>.value();
    }
    final existingInit = _initFuture;
    if (existingInit != null) {
      return existingInit;
    }

    final count = resolveComputePoolSize(
      processorCount: _processorCountOverride ?? Platform.numberOfProcessors,
      maxWorkers: maxWorkers ?? 4,
    );
    final epoch = _epoch;
    final future = _startWorkers(epoch: epoch, count: count);
    _initFuture = future;
    return future;
  }

  Future<void> _startWorkers({required int epoch, required int count}) async {
    final spawned = <_IsolateWorker>[];
    try {
      await Future.wait(<Future<void>>[
        for (var i = 0; i < count; i++) _spawnInto(epoch, spawned),
      ]);

      if (epoch != _epoch || _disposing) {
        _killAll(spawned);
        return;
      }

      _workers.addAll(spawned);
      _initialized = true;
      _drainQueue();
    } catch (_) {
      _killAll(spawned);
      rethrow;
    } finally {
      if (epoch == _epoch) {
        _initFuture = null;
      }
    }
  }

  /// Spawns one worker, keeping it only while [epoch] is still the current one.
  Future<void> _spawnInto(int epoch, List<_IsolateWorker> spawned) async {
    final worker = await _spawnWorker(epoch);
    if (epoch != _epoch || _disposing) {
      worker.kill();
      return;
    }
    spawned.add(worker);
  }

  void _killAll(List<_IsolateWorker> workers) {
    for (final worker in workers) {
      worker.kill();
    }
  }

  @override
  Future<R> execute<R>(ComputeTask<R> task) {
    if (_disposing) {
      return Future<R>.error(StateError('ComputePool is disposed'));
    }

    final completer = Completer<R>();
    _queue.add(_QueuedTask<R>(task, completer));

    if (!_initialized) {
      unawaited(init().catchError(_failAllQueued));
    } else {
      _drainQueue();
    }

    return completer.future;
  }

  void _drainQueue() {
    while (_queue.isNotEmpty) {
      final worker = _findIdleWorker();
      if (worker == null) {
        return;
      }
      final queued = _queue.removeFirst();
      worker.run(queued);
    }
  }

  _IsolateWorker? _findIdleWorker() {
    for (final worker in _workers) {
      if (worker.isIdle) {
        return worker;
      }
    }
    return null;
  }

  Future<_IsolateWorker> _spawnWorker(int epoch) {
    return _IsolateWorker.spawn(
      onIdle: _drainQueue,
      onUnexpectedExit: (worker) => _handleWorkerExit(worker, epoch),
    );
  }

  void _handleWorkerExit(_IsolateWorker deadWorker, int epoch) {
    _workers.remove(deadWorker);
    if (epoch != _epoch || _disposing || !_initialized) {
      return;
    }

    unawaited(
      _spawnWorker(epoch).then(
        (replacement) {
          if (epoch != _epoch || _disposing || !_initialized) {
            replacement.kill();
            return;
          }
          _workers.add(replacement);
          _drainQueue();
        },
        onError: (Object error, StackTrace stackTrace) {
          if (epoch == _epoch && !_disposing && _workers.isEmpty) {
            _failAllQueued(error, stackTrace);
          }
        },
      ),
    );
  }

  void _failAllQueued(Object error, StackTrace stackTrace) {
    while (_queue.isNotEmpty) {
      final queued = _queue.removeFirst();
      if (!queued.completer.isCompleted) {
        queued.completer.completeError(error, stackTrace);
      }
    }
  }

  @override
  Future<void> dispose() async {
    _disposing = true;
    _initialized = false;
    _initFuture = null;
    _epoch++;

    try {
      final workers = List<_IsolateWorker>.of(_workers);
      _workers.clear();
      _killAll(workers);
      _failAllQueued(StateError('ComputePool disposed'), StackTrace.current);
    } finally {
      _disposing = false;
    }
  }

  /// Force-kills a worker isolate without marking it intentionally disposed so
  /// tests can verify `onExit` failure propagation and automatic respawn.
  @visibleForTesting
  void killWorkerForTest(int index) {
    _workers[index].simulateCrash();
  }
}
