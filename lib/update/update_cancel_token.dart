import 'dart:async';

import 'package:ssb_runner/update/update_errors.dart';

/// Cooperative cancellation token for one download task.
class UpdateCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);
}

/// Wraps [source] so cancelling [token] ends the stream promptly.
Stream<T> cancellableStream<T>(Stream<T> source, UpdateCancelToken token) {
  late StreamController<T> controller;
  StreamSubscription<T>? subscription;

  void handleCancel() {
    unawaited(subscription?.cancel());
    subscription = null;
    if (!controller.isClosed) {
      controller.addError(const UpdateException(UpdateFailure.cancelled));
      unawaited(controller.close());
    }
  }

  controller = StreamController<T>(
    onListen: () {
      if (token.isCancelled) {
        handleCancel();
        return;
      }
      token.onCancel(handleCancel);
      subscription = source.listen(
        controller.add,
        onError: controller.addError,
        onDone: () {
          subscription = null;
          unawaited(controller.close());
        },
      );
    },
    onPause: () => subscription?.pause(),
    onResume: () => subscription?.resume(),
    onCancel: () async {
      token.removeListener(handleCancel);
      final active = subscription;
      subscription = null;
      await active?.cancel();
    },
  );
  return controller.stream;
}
