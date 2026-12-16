part of 'contest_manager.dart';

extension _ContestManagerUpdateCompletion on ContestManager {
  Future<bool> _completeRun(
    TrainingRunMetadata run,
    ContestType contestType,
    String endReason,
    List<TrainingRunEvent> events,
  ) async {
    final eventsSaved = await _records.persistEvents(run.runId, events);
    final reviewSaved = await _reviews.finish(run, contestType, endReason);
    return eventsSaved && reviewSaved;
  }
}
