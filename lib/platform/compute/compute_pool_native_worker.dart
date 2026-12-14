part of 'compute_pool_native.dart';

/// One queued task and the completer its caller is waiting on.
class _QueuedTask<R> {
  new(this.task, this.completer);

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

/// The ports and the isolate handle one worker owns.
class _WorkerLink {
  const new({
    required this.isolate,
    required this.commands,
    required this.responses,
    required this.exits,
  });

  final Isolate isolate;
  final SendPort commands;
  final RawReceivePort responses;
  final RawReceivePort exits;

  void closePorts() {
    responses.close();
    exits.close();
  }
}

/// `(task id, succeeded, payload, stack trace text)` answered by a worker.
typedef _WorkerResponse = (int id, bool ok, Object? payload, String? stack);

/// Completes once a freshly spawned isolate sent its command port.
///
/// An isolate that exits before that point is reported as a startup failure
/// instead of leaving the handshake pending forever.
class _WorkerHandshake {
  new();

  final Completer<SendPort> _commands = Completer<SendPort>();

  Future<SendPort> get commands => _commands.future;

  void accept(Object? message) {
    if (message is SendPort && !_commands.isCompleted) {
      _commands.complete(message);
    }
  }

  void failEarly() {
    if (!_commands.isCompleted) {
      _commands.completeError(
        StateError('Compute worker isolate exited before handshake'),
      );
    }
  }
}

/// Routes a message from the worker isolate to the worker or the handshake.
void _routeWorkerMessage(
  _WorkerHandshake handshake,
  _IsolateWorker? worker,
  Object? message,
) {
  if (worker != null) {
    worker._handleMessage(message);
    return;
  }
  handshake.accept(message);
}

class _IsolateWorker {
  new _(this._link, {required this.onIdle, required this.onUnexpectedExit});

  final _WorkerLink _link;
  final void Function() onIdle;
  final void Function(_IsolateWorker worker) onUnexpectedExit;

  int _nextTaskId = 0;
  int? _activeTaskId;
  _QueuedTask<Object?>? _activeTask;
  bool _alive = true;
  bool _disposed = false;

  bool get isIdle => _alive && !_disposed && _activeTask == null;

  static Future<_IsolateWorker> spawn({
    required void Function() onIdle,
    required void Function(_IsolateWorker worker) onUnexpectedExit,
  }) async {
    final receivePort = RawReceivePort();
    final exitPort = RawReceivePort();
    final handshake = _WorkerHandshake();
    _IsolateWorker? worker;

    void onMessage(Object? message) {
      _routeWorkerMessage(handshake, worker, message);
    }

    receivePort.handler = onMessage;

    exitPort.handler = (_) {
      handshake.failEarly();
      worker?._handleUnexpectedExit();
    };

    try {
      final isolate = await Isolate.spawn(
        _workerMain,
        receivePort.sendPort,
        errorsAreFatal: false,
        onExit: exitPort.sendPort,
      );
      final link = _WorkerLink(
        isolate: isolate,
        commands: await handshake.commands,
        responses: receivePort,
        exits: exitPort,
      );
      final created = _IsolateWorker._(
        link,
        onIdle: onIdle,
        onUnexpectedExit: onUnexpectedExit,
      );
      worker = created;
      return created;
    } catch (_) {
      receivePort.close();
      exitPort.close();
      rethrow;
    }
  }

  void run(_QueuedTask<Object?> queued) {
    final id = _nextTaskId++;
    _activeTaskId = id;
    _activeTask = queued;
    try {
      _link.commands.send((id, queued.task));
    } on Object catch (error, stackTrace) {
      _clearActiveTask();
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

    final queued = _takeActiveTask();
    if (queued != null) {
      _settle(queued, ok: ok, payload: payload, stackText: stackText);
    }

    if (isIdle) {
      onIdle();
    }
  }

  void _settle(
    _QueuedTask<Object?> queued, {
    required bool ok,
    required Object? payload,
    required String? stackText,
  }) {
    if (ok) {
      queued.completeSuccess(payload);
      return;
    }
    queued.completeError(
      payload ?? StateError('Compute task failed'),
      _stackFrom(stackText),
    );
  }

  void _clearActiveTask() {
    _activeTaskId = null;
    _activeTask = null;
  }

  _QueuedTask<Object?>? _takeActiveTask() {
    final queued = _activeTask;
    _clearActiveTask();
    return queued;
  }

  void _handleUnexpectedExit() {
    if (_disposed || !_alive) {
      return;
    }
    _alive = false;
    _link.closePorts();
    _failActiveTask(StateError('Compute worker isolate exited unexpectedly'));
    onUnexpectedExit(this);
  }

  void kill() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _alive = false;
    _link.closePorts();
    _failActiveTask(StateError('ComputePool disposed'));
    _link.isolate.kill(priority: Isolate.immediate);
  }

  void simulateCrash() {
    _link.isolate.kill(priority: Isolate.immediate);
  }

  void _failActiveTask(Object error) {
    _takeActiveTask()?.completeError(error, StackTrace.current);
  }
}

/// Keeps a submitted stack trace readable without leaking a raw string.
StackTrace _stackFrom(String? stackText) {
  if (stackText == null) {
    return StackTrace.current;
  }
  return StackTrace.fromString(stackText);
}

void _workerMain(SendPort mainPort) {
  final receivePort = RawReceivePort();
  mainPort.send(receivePort.sendPort);

  void onMessage(Object? message) {
    unawaited(_handleTaskMessage(mainPort, message));
  }

  receivePort.handler = onMessage;
}

Future<void> _handleTaskMessage(SendPort mainPort, Object? message) async {
  if (message is! (int, ComputeTask<Object?>)) {
    return;
  }
  final (id, task) = message;
  try {
    final result = await task();
    _reportResult(mainPort, id, result);
  } on Object catch (error, stackTrace) {
    _reportFailure(mainPort, id, error, stackTrace);
  }
}

/// Sends a successful payload; a payload that cannot cross isolates is
/// reported as its text instead of escaping the worker.
void _reportResult(SendPort mainPort, int id, Object? result) {
  try {
    mainPort.send((id, true, result, null));
  } on Object catch (error, stackTrace) {
    mainPort.send((id, false, error.toString(), stackTrace.toString()));
  }
}

void _reportFailure(
  SendPort mainPort,
  int id,
  Object error,
  StackTrace stackTrace,
) {
  try {
    mainPort.send((id, false, error, stackTrace.toString()));
  } on Object catch (_) {
    mainPort.send((id, false, error.toString(), stackTrace.toString()));
  }
}
