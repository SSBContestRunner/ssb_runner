import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'compute_pool_base.dart';

/// Process-wide fixed isolate pool for native platforms.
final ComputePool computePool = NativeComputePool();

/// Fixed-size isolate worker pool that warms all workers up front and dispatches
/// queued tasks iteratively without recursive microtask scheduling.
class NativeComputePool implements ComputePool {
  NativeComputePool({int? processorCount})
      : _processorCountOverride = processorCount;

  final int? _processorCountOverride;
  final List<_IsolateWorker> _workers = <_IsolateWorker>[];
  final Queue<_QueuedTask<dynamic>> _queue = Queue<_QueuedTask<dynamic>>();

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
        for (var i = 0; i < count; i++)
          _spawnWorker(epoch).then((worker) {
            if (epoch != _epoch || _disposing) {
              worker.kill();
            } else {
              spawned.add(worker);
            }
          }),
      ]);

      if (epoch != _epoch || _disposing) {
        for (final worker in spawned) {
          worker.kill();
        }
        return;
      }

      _workers.addAll(spawned);
      _initialized = true;
      _drainQueue();
    } catch (_) {
      for (final worker in spawned) {
        worker.kill();
      }
      rethrow;
    } finally {
      if (epoch == _epoch) {
        _initFuture = null;
      }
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
      unawaited(
        init().catchError(
          (Object error, StackTrace stackTrace) =>
              _failAllQueued(error, stackTrace),
        ),
      );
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
      for (final worker in workers) {
        worker.kill();
      }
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

class _QueuedTask<R> {
  _QueuedTask(this.task, this.completer);

  final ComputeTask<R> task;
  final Completer<R> completer;

  void completeSuccess(Object? value) {
    if (!completer.isCompleted) {
      completer.complete(value as R);
    }
  }

  void completeError(Object error, StackTrace stackTrace) {
    if (!completer.isCompleted) {
      completer.completeError(error, stackTrace);
    }
  }
}

typedef _WorkerResponse = (int id, bool ok, Object? payload, String? stack);

class _IsolateWorker {
  _IsolateWorker._(
    this._isolate,
    this._sendPort,
    this._receivePort,
    this._exitPort, {
    required this.onIdle,
    required this.onUnexpectedExit,
  });

  final Isolate _isolate;
  final SendPort _sendPort;
  final RawReceivePort _receivePort;
  final RawReceivePort _exitPort;
  final void Function() onIdle;
  final void Function(_IsolateWorker worker) onUnexpectedExit;

  int _nextTaskId = 0;
  int? _activeTaskId;
  _QueuedTask<dynamic>? _activeTask;
  bool _alive = true;
  bool _disposed = false;

  bool get isIdle => _alive && !_disposed && _activeTask == null;

  static Future<_IsolateWorker> spawn({
    required void Function() onIdle,
    required void Function(_IsolateWorker worker) onUnexpectedExit,
  }) async {
    final receivePort = RawReceivePort();
    final exitPort = RawReceivePort();
    final handshake = Completer<SendPort>();
    _IsolateWorker? worker;

    receivePort.handler = (Object? message) {
      final activeWorker = worker;
      if (activeWorker == null) {
        if (message is SendPort && !handshake.isCompleted) {
          handshake.complete(message);
        }
        return;
      }
      activeWorker._handleMessage(message);
    };

    exitPort.handler = (Object? _) {
      if (!handshake.isCompleted) {
        handshake.completeError(
          StateError('Compute worker isolate exited before handshake'),
        );
      }
      worker?._handleUnexpectedExit();
    };

    try {
      final isolate = await Isolate.spawn(
        _workerMain,
        receivePort.sendPort,
        errorsAreFatal: false,
        onExit: exitPort.sendPort,
      );
      final sendPort = await handshake.future;
      worker = _IsolateWorker._(
        isolate,
        sendPort,
        receivePort,
        exitPort,
        onIdle: onIdle,
        onUnexpectedExit: onUnexpectedExit,
      );
      return worker;
    } catch (_) {
      receivePort.close();
      exitPort.close();
      rethrow;
    }
  }

  void run(_QueuedTask<dynamic> queued) {
    final id = _nextTaskId++;
    _activeTaskId = id;
    _activeTask = queued;
    try {
      _sendPort.send((id, queued.task));
    } catch (error, stackTrace) {
      _activeTaskId = null;
      _activeTask = null;
      queued.completeError(error, stackTrace);
      onIdle();
    }
  }

  void _handleMessage(Object? message) {
    if (message is! _WorkerResponse) {
      return;
    }
    final (id, ok, payload, stackText) = message;
    if (id != _activeTaskId) {
      return;
    }

    final queued = _activeTask;
    _activeTaskId = null;
    _activeTask = null;

    if (queued != null) {
      if (ok) {
        queued.completeSuccess(payload);
      } else {
        final stackTrace = stackText == null
            ? StackTrace.current
            : StackTrace.fromString(stackText);
        queued.completeError(
          payload ?? StateError('Compute task failed'),
          stackTrace,
        );
      }
    }

    if (isIdle) {
      onIdle();
    }
  }

  void _handleUnexpectedExit() {
    if (_disposed || !_alive) {
      return;
    }
    _alive = false;
    _closePorts();

    final queued = _activeTask;
    _activeTaskId = null;
    _activeTask = null;
    queued?.completeError(
      StateError('Compute worker isolate exited unexpectedly'),
      StackTrace.current,
    );

    onUnexpectedExit(this);
  }

  void kill() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _alive = false;
    _closePorts();

    final queued = _activeTask;
    _activeTaskId = null;
    _activeTask = null;
    queued?.completeError(
      StateError('ComputePool disposed'),
      StackTrace.current,
    );

    _isolate.kill(priority: Isolate.immediate);
  }

  void simulateCrash() {
    _isolate.kill(priority: Isolate.immediate);
  }

  void _closePorts() {
    _receivePort.close();
    _exitPort.close();
  }
}

void _workerMain(SendPort mainPort) {
  final receivePort = RawReceivePort();
  mainPort.send(receivePort.sendPort);

  receivePort.handler = (Object? message) async {
    if (message is! (int, ComputeTask<dynamic>)) {
      return;
    }
    final (id, task) = message;
    try {
      final result = await task();
      try {
        mainPort.send((id, true, result, null));
      } catch (sendError, sendStack) {
        mainPort.send((
          id,
          false,
          sendError.toString(),
          sendStack.toString(),
        ));
      }
    } catch (error, stackTrace) {
      try {
        mainPort.send((id, false, error, stackTrace.toString()));
      } catch (_) {
        mainPort.send((id, false, error.toString(), stackTrace.toString()));
      }
    }
  };
}
