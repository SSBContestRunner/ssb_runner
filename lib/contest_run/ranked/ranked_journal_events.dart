/// Event type prefixes written by the ranked journal into the shared event log.
const String rankedServedEventType = 'ranked.served';
const String rankedAnswerEventType = 'ranked.answer';
const String rankedFinishEventType = 'ranked.finish';

/// Whether [eventType] belongs to the local ranked run journal.
///
/// History backups exclude these rows: a ranked draft is only valid inside its
/// own process and must never be restored onto another device.
bool isRankedJournalEventType(String eventType) =>
    eventType.startsWith('ranked.');

/// One question served at [atMs] milliseconds from the run's anchor.
class RankedServed {
  const new({required this.ordinal, required this.atMs});

  final int ordinal;
  final int atMs;
}

/// One typed answer recorded at [atMs] milliseconds from the run's anchor.
class RankedAnswer {
  const new({
    required this.ordinal,
    required this.atMs,
    required this.callsign,
    required this.exchange,
  });

  final int ordinal;
  final int atMs;
  final String callsign;
  final String exchange;
}

/// One finished ranked run reconstructed from its persisted journal rows.
class RankedDraftJournal {
  const new({
    required this.runId,
    required this.served,
    required this.answers,
    this.finishedAtMs,
  });

  final String runId;
  final List<RankedServed> served;
  final List<RankedAnswer> answers;
  final int? finishedAtMs;

  bool get isFinished => finishedAtMs != null;
  bool get hasServed => served.isNotEmpty;
  String get lastOrdinal => served.isEmpty ? '' : '${served.last.ordinal}';
}
