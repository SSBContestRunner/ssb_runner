import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/listening_review/practice_run_legacy_builder.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/pending_replay.dart'
    show unknownReplayField;
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

QsoTableData _qso({
  int id = 1,
  String runId = 'run-1',
  String callsign = 'A1AAA',
  String callsignCorrect = 'A1AAA',
  String exchange = '001',
  String exchangeCorrect = '001',
  bool isMarked = false,
}) => QsoTableData(
  id: id,
  utcInSeconds: 0,
  runId: runId,
  stationCallsign: 'MYCALL',
  callsign: callsign,
  callsignCorrect: callsignCorrect,
  exchange: exchange,
  exchangeCorrect: exchangeCorrect,
  isMarked: isMarked,
);

EventLogTableData _event({
  int id = 1,
  String runId = 'run-2',
  String eventType = 'run-start',
  String payload = '{}',
  int createdAtUtc = 1794000000000,
}) => EventLogTableData(
  id: id,
  runId: runId,
  elapsedMs: 0,
  eventType: eventType,
  payload: payload,
  createdAtUtc: createdAtUtc,
);

TrainingRunMetadata _metadata(String runId) => TrainingRunMetadata(
  session: const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  environment: const TrainingRunEnvironment(
    seeds: TrainingSeeds(questionSeed: 7, audioSeed: 7),
  ),
  start: TrainingRunStart(
    runId: runId,
    startedAt: DateTime.utc(2026, 11, 10, 10),
  ),
);

TrainingRunReview _reviewFromQsos(String runId, List<QsoTableData> qsos) =>
    TrainingRunReview.fromQsos(
      metadata: _metadata(runId),
      qsos: qsos,
      score: 0,
      timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 11, 10, 11)),
    );

TrainingRunReview _reviewWithCounts({
  required String runId,
  required int qsoCount,
  required int correctCount,
}) => TrainingRunReview(
  metadata: _metadata(runId),
  tally: TrainingRunTally(
    score: TrainingRunScore(
      score: 0,
      qsoCount: qsoCount,
      correctCount: correctCount,
    ),
    errors: const TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 11, 10, 11)),
);

String _headerPayload({
  String contestId = 'CQ-WPX',
  String contestName = 'CQ WPX',
  String modeId = 'run',
  String difficultyId = 'standard',
}) => jsonEncode(<String, Object?>{
  'contestId': contestId,
  'contestName': contestName,
  'modeId': modeId,
  'difficultyId': difficultyId,
  'questionSeed': 7,
  'audioSeed': 7,
  'accentId': 'auto',
});

void main() {
  test('a review with matching rows keeps its own score line', () {
    final qsos = [
      _qso(),
      _qso(id: 2, callsign: 'A1AAB', callsignCorrect: 'A1AAC'),
    ];

    final entries = buildLegacyPracticeRuns(
      qsos: qsos,
      events: const [],
      reviews: [_reviewFromQsos('run-1', qsos)],
    );

    expect(entries, hasLength(1));
    final entry = entries.single;
    expect(entry.summary.runId, 'run-1');
    expect(entry.summary.setup.source, PracticeRunSource.review);
    expect(entry.summary.setup.contest.contestId, 'CQ-WPX');
    expect(entry.summary.counts.effectiveQsoCount, 2);
    expect(entry.summary.counts.correctQsoCount, 1);
    expect(entry.summary.counts.errorRecordCount, 1);
    expect(entry.hasReviewSnapshot, isTrue);
    expect(entry.summary.schedule.startedAtUtc, DateTime.utc(2026, 11, 10, 10));
    expect(entry.summary.schedule.endedAtUtc, DateTime.utc(2026, 11, 10, 11));
    expect(entry.summary.schedule.startedAtEstimated, isFalse);
  });

  test('a review without rows falls back to the summary counts', () {
    final entries = buildLegacyPracticeRuns(
      qsos: const [],
      events: const [],
      reviews: [
        _reviewWithCounts(runId: 'run-1', qsoCount: 8, correctCount: 6),
      ],
    );

    final counts = entries.single.summary.counts;
    expect(counts.effectiveQsoCount, 8);
    expect(counts.correctQsoCount, 6);
    expect(counts.totalRecordCount, 0);
    expect(counts.errorRecordCount, 2);
  });

  test('a summary with more correct than worked rows reports no errors', () {
    final entries = buildLegacyPracticeRuns(
      qsos: const [],
      events: const [],
      reviews: [
        _reviewWithCounts(runId: 'run-1', qsoCount: 1, correctCount: 5),
      ],
    );

    expect(entries.single.summary.counts.errorRecordCount, 0);
  });

  test('duplicate and blank review run ids are skipped', () {
    final review = _reviewWithCounts(
      runId: 'run-1',
      qsoCount: 1,
      correctCount: 1,
    );

    final entries = buildLegacyPracticeRuns(
      qsos: const [],
      events: const [],
      reviews: [
        review,
        _reviewWithCounts(runId: 'run-1', qsoCount: 9, correctCount: 9),
        _reviewWithCounts(runId: '   ', qsoCount: 9, correctCount: 9),
      ],
    );

    expect(entries, hasLength(1));
    expect(entries.single.summary.counts.effectiveQsoCount, 1);
  });

  test('rows without a run id are ignored', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [_qso(runId: '  ')],
      events: const [],
      reviews: const [],
    );

    expect(entries, isEmpty);
  });

  test('a row-only run without a header stays unknown', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [
        _qso(runId: 'run-2'),
        _qso(id: 2, runId: 'run-2', isMarked: true),
      ],
      events: const [],
      reviews: const [],
    );

    final summary = entries.single.summary;
    expect(summary.runId, 'run-2');
    expect(summary.setup.source, PracticeRunSource.qso);
    expect(summary.setup.contest.contestId, isNull);
    expect(summary.setup.modeId, isNull);
    expect(summary.schedule.startedAtUtc, isNull);
    expect(summary.schedule.startedAtEstimated, isFalse);
    expect(summary.counts.totalRecordCount, 2);
    expect(summary.counts.markedRecordCount, 1);
    expect(entries.single.reviewJson, isNull);
  });

  test('a run-start header restores the setup and an estimated start', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [_qso(runId: 'run-2')],
      events: [_event(payload: _headerPayload())],
      reviews: const [],
    );

    final summary = entries.single.summary;
    expect(summary.setup.source, PracticeRunSource.header);
    expect(summary.setup.contest.contestId, 'CQ-WPX');
    expect(summary.setup.contest.contestName, 'CQ WPX');
    expect(summary.setup.modeId, 'run');
    expect(summary.setup.difficultyId, 'standard');
    expect(summary.schedule.startedAtEstimated, isTrue);
    expect(
      summary.schedule.startedAtUtc,
      DateTime.fromMillisecondsSinceEpoch(1794000000000, isUtc: true),
    );
  });

  test('unknown header fields are dropped', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [_qso(runId: 'run-2')],
      events: [
        _event(
          payload: _headerPayload(
            contestName: unknownReplayField,
            modeId: '',
            difficultyId: unknownReplayField,
          ),
        ),
      ],
      reviews: const [],
    );

    final setup = entries.single.summary.setup;
    expect(setup.contest.contestId, 'CQ-WPX');
    expect(setup.contest.contestName, isNull);
    expect(setup.modeId, isNull);
    expect(setup.difficultyId, isNull);
  });

  test('a header without a usable timestamp leaves the start unknown', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [_qso(runId: 'run-2')],
      events: [_event(payload: _headerPayload(), createdAtUtc: 0)],
      reviews: const [],
    );

    final schedule = entries.single.summary.schedule;
    expect(schedule.startedAtUtc, isNull);
    expect(schedule.startedAtEstimated, isTrue);
  });

  test('only the first valid run-start header of a run is used', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [_qso(runId: 'run-2')],
      events: [
        _event(eventType: 'answer'),
        _event(id: 2, payload: _headerPayload(contestId: 'ARRL-DX')),
        _event(id: 3, payload: _headerPayload(contestId: 'CQ-WW-SSB')),
      ],
      reviews: const [],
    );

    expect(entries.single.summary.setup.contest.contestId, 'ARRL-DX');
  });

  test('unusable header payloads are ignored', () {
    final entries = buildLegacyPracticeRuns(
      qsos: [_qso(runId: 'run-2')],
      events: [
        _event(payload: 'not json'),
        _event(id: 2, payload: '[]'),
        _event(id: 3, payload: _headerPayload(contestId: '')),
        _event(id: 4, payload: _headerPayload(contestId: unknownReplayField)),
      ],
      reviews: const [],
    );

    expect(entries.single.summary.setup.source, PracticeRunSource.qso);
  });

  test('a review wins over the rows of the same run', () {
    final qsos = [_qso()];

    final entries = buildLegacyPracticeRuns(
      qsos: qsos,
      events: const [],
      reviews: [_reviewFromQsos('run-1', qsos)],
    );

    expect(entries, hasLength(1));
    expect(entries.single.summary.setup.source, PracticeRunSource.review);
  });
}
