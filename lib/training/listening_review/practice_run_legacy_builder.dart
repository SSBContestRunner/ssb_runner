import 'dart:convert';

import 'package:ssb_runner/contest_run/new/recorded_run_header.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/listening_review/practice_run_counts.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/pending_replay.dart'
    show unknownReplayField;
import 'package:ssb_runner/training/session_review.dart';

/// Builds catalogue entries from pre-v8 data without inventing missing facts.
List<PracticeRunEntry> buildLegacyPracticeRuns({
  required List<QsoTableData> qsos,
  required List<EventLogTableData> events,
  required List<TrainingRunReview> reviews,
}) {
  final entries = <String, PracticeRunEntry>{};
  final qsosByRun = _qsosByRun(qsos);
  final headers = _headersByRun(events);
  _addReviewedRuns(entries, reviews, qsosByRun);
  _addQsoRuns(entries, qsosByRun, headers);
  return entries.values.toList();
}

Map<String, List<QsoTableData>> _qsosByRun(List<QsoTableData> qsos) {
  final byRun = <String, List<QsoTableData>>{};
  for (final qso in qsos) {
    if (qso.runId.trim().isEmpty) continue;
    (byRun[qso.runId] ??= <QsoTableData>[]).add(qso);
  }
  return byRun;
}

void _addReviewedRuns(
  Map<String, PracticeRunEntry> entries,
  List<TrainingRunReview> reviews,
  Map<String, List<QsoTableData>> qsosByRun,
) {
  for (final review in reviews) {
    final runId = review.metadata.runId;
    if (runId.trim().isEmpty || entries.containsKey(runId)) continue;
    entries[runId] = _entryFromReview(
      review,
      qsosByRun[runId] ?? const <QsoTableData>[],
    );
  }
}

void _addQsoRuns(
  Map<String, PracticeRunEntry> entries,
  Map<String, List<QsoTableData>> qsosByRun,
  Map<String, ({RecordedRunHeader header, int createdAtUtc})> headers,
) {
  for (final run in qsosByRun.entries) {
    if (entries.containsKey(run.key)) continue;
    entries[run.key] = _entryFromQsoRun(run.key, run.value, headers[run.key]);
  }
}

PracticeRunEntry _entryFromReview(
  TrainingRunReview review,
  List<QsoTableData> qsos,
) {
  final counts = qsos.isEmpty
      ? _summaryOnlyCounts(review)
      : practiceRunCountsWithReview(qsos, review);
  final summary = PracticeRunSummary(
    runId: review.metadata.runId,
    schedule: PracticeRunSchedule(
      startedAtUtc: review.metadata.startedAt,
      endedAtUtc: review.endedAt,
    ),
    setup: PracticeRunSetup(
      contest: PracticeRunContest(
        contestId: review.metadata.contestId,
        contestName: review.metadata.contestName,
      ),
      modeId: review.metadata.modeId,
      difficultyId: review.metadata.difficultyId,
      source: PracticeRunSource.review,
    ),
    counts: counts,
  );
  return PracticeRunEntry(summary: summary, reviewJson: review.encode());
}

PracticeRunCounts _summaryOnlyCounts(TrainingRunReview review) {
  final wrong = review.qsoCount - review.correctCount;
  return PracticeRunCounts(
    score: QsoScoreCounts(
      effective: review.qsoCount,
      correct: review.correctCount,
    ),
    records: QsoRecordCounts(errors: wrong < 0 ? 0 : wrong),
  );
}

PracticeRunEntry _entryFromQsoRun(
  String runId,
  List<QsoTableData> qsos,
  ({RecordedRunHeader header, int createdAtUtc})? recovered,
) {
  final counts = practiceRunCountsFor(qsos);
  final header = recovered?.header;
  final summary = PracticeRunSummary(
    runId: runId,
    schedule: PracticeRunSchedule(
      startedAtUtc: _approxStart(recovered?.createdAtUtc),
      startedAtEstimated: recovered != null,
    ),
    setup: header == null
        ? const PracticeRunSetup(contest: PracticeRunContest())
        : PracticeRunSetup(
            contest: PracticeRunContest(
              contestId: _known(header.contestId),
              contestName: _known(header.contestName),
            ),
            modeId: _known(header.modeId),
            difficultyId: _known(header.difficultyId),
            source: PracticeRunSource.header,
          ),
    counts: counts,
  );
  return PracticeRunEntry(summary: summary);
}

DateTime? _approxStart(int? createdAtUtc) {
  if (createdAtUtc == null || createdAtUtc <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(createdAtUtc, isUtc: true);
}

String? _known(String value) =>
    value.isEmpty || value == unknownReplayField ? null : value;

Map<String, ({RecordedRunHeader header, int createdAtUtc})> _headersByRun(
  List<EventLogTableData> events,
) {
  final headers = <String, ({RecordedRunHeader header, int createdAtUtc})>{};
  for (final event in events) {
    if (event.eventType != 'run-start' || headers.containsKey(event.runId)) {
      continue;
    }
    final header = _parseHeader(event.payload);
    if (header != null) {
      headers[event.runId] = (header: header, createdAtUtc: event.createdAtUtc);
    }
  }
  return headers;
}

RecordedRunHeader? _parseHeader(String payload) {
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, Object?>) return null;
    final header = RecordedRunHeader.fromJson(decoded);
    if (header.contestId == unknownReplayField ||
        header.contestId.trim().isEmpty) {
      return null;
    }
    return header;
  } on Object {
    return null;
  }
}
