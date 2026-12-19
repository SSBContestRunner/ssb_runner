part of 'contest_state_change_handler.dart';

extension ContestHandlerWriteFlush on ContestHandlerBase {
  /// Waits for every QSO write that has already started.
  Future<void> flushPendingWrites() async {
    while (_pendingWrites.isNotEmpty) {
      await Future.wait(_pendingWrites.toList());
    }
  }
}
