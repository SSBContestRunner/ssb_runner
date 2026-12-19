part of 'contest_running_manager.dart';

extension ContestRunningManagerStateQueries on ContestRunningManager {
  /// Whether the current question may still change its draft star.
  bool get acceptsDraftMark {
    final state = currentState;
    return state is! SigningOff && state is! SpSigningOff;
  }

  /// Waits for already accepted QSO writes without waiting for audio tails.
  Future<void> flushPersistence() async {
    await contestOperationEventHandler.flush();
    await _contestStateChangeHandler.flushPendingWrites();
  }
}
