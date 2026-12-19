part of 'contest_operation_event_handler.dart';

extension ContestOperationEventHandlerQueue on ContestOperationEventHandler {
  /// Waits for commands that were queued before this handler was stopped.
  Future<void> flush() => _tail;
}
