import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/qso_review_flags.dart';

QsoTableData _qso({
  String callsign = 'A1AAA',
  String callsignCorrect = 'A1AAA',
  String exchange = '001',
  String exchangeCorrect = '001',
  bool isMarked = false,
}) => QsoTableData(
  id: 1,
  utcInSeconds: 0,
  runId: 'run-1',
  stationCallsign: 'MYCALL',
  callsign: callsign,
  callsignCorrect: callsignCorrect,
  exchange: exchange,
  exchangeCorrect: exchangeCorrect,
  isMarked: isMarked,
);

void main() {
  group('PracticeRunSource', () {
    test('fromId resolves known ids and falls back to qso', () {
      expect(PracticeRunSource.fromId('review'), PracticeRunSource.review);
      expect(PracticeRunSource.fromId('header'), PracticeRunSource.header);
      expect(PracticeRunSource.fromId('qso'), PracticeRunSource.qso);
      expect(PracticeRunSource.fromId('nope'), PracticeRunSource.qso);
      expect(PracticeRunSource.fromId(null), PracticeRunSource.qso);
    });
  });

  group('PracticeRunContest', () {
    test('displayName prefers the contest name', () {
      expect(
        const PracticeRunContest(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
        ).displayName,
        'CQ WPX',
      );
    });

    test('displayName falls back to the id when the name is blank', () {
      expect(
        const PracticeRunContest(
          contestId: 'CQ-WPX',
          contestName: '   ',
        ).displayName,
        'CQ-WPX',
      );
      expect(
        const PracticeRunContest(contestId: 'CQ-WPX').displayName,
        'CQ-WPX',
      );
    });

    test('displayName is empty when nothing is known', () {
      expect(const PracticeRunContest().displayName, '');
    });
  });

  group('counts', () {
    test('an empty score line has zero accuracy', () {
      expect(const QsoScoreCounts().accuracy, 0);
    });

    test('accuracy is the correct share of the effective count', () {
      expect(
        const QsoScoreCounts(effective: 8, correct: 6).accuracy,
        closeTo(0.75, 1e-9),
      );
    });

    test('the review queue adds errors and marks', () {
      expect(
        const QsoRecordCounts(total: 8, errors: 2, marked: 3).reviewQueue,
        5,
      );
    });

    test('run counts expose the score and record projections', () {
      const counts = PracticeRunCounts(
        score: QsoScoreCounts(effective: 6, correct: 4),
        records: QsoRecordCounts(total: 8, errors: 2, marked: 3),
      );

      expect(counts.effectiveQsoCount, 6);
      expect(counts.correctQsoCount, 4);
      expect(counts.accuracy, closeTo(4 / 6, 1e-9));
      expect(counts.totalRecordCount, 8);
      expect(counts.errorRecordCount, 2);
      expect(counts.markedRecordCount, 3);
      expect(counts.hasDetails, isTrue);
      expect(counts.duplicateRecordCount, 2);
    });

    test('a run without records has no details and no duplicates', () {
      const counts = PracticeRunCounts(
        score: QsoScoreCounts(effective: 4, correct: 4),
      );

      expect(counts.hasDetails, isFalse);
      expect(counts.duplicateRecordCount, 0);
    });
  });

  group('PracticeRunSummary', () {
    const summary = PracticeRunSummary(
      runId: 'run-1',
      schedule: PracticeRunSchedule(),
      setup: PracticeRunSetup(
        contest: PracticeRunContest(contestId: 'CQ-WPX', contestName: 'CQ WPX'),
      ),
      counts: PracticeRunCounts(),
    );

    test('contestName comes from the setup', () {
      expect(summary.contestName, 'CQ WPX');
    });

    test('copyWithCounts keeps identity and swaps the counts', () {
      const next = PracticeRunCounts(
        score: QsoScoreCounts(effective: 2, correct: 1),
      );
      final copy = summary.copyWithCounts(next);

      expect(copy.runId, summary.runId);
      expect(copy.setup, same(summary.setup));
      expect(copy.schedule, same(summary.schedule));
      expect(copy.counts, same(next));
    });
  });

  group('PracticeRunEntry', () {
    const summary = PracticeRunSummary(
      runId: 'run-1',
      schedule: PracticeRunSchedule(),
      setup: PracticeRunSetup(contest: PracticeRunContest()),
      counts: PracticeRunCounts(),
    );

    test('hasReviewSnapshot requires a non-empty snapshot', () {
      const entry = PracticeRunEntry(summary: summary);

      expect(entry.hasReviewSnapshot, isFalse);
      expect(
        const PracticeRunEntry(
          summary: summary,
          reviewJson: '',
        ).hasReviewSnapshot,
        isFalse,
      );
      expect(
        const PracticeRunEntry(
          summary: summary,
          reviewJson: '{}',
        ).hasReviewSnapshot,
        isTrue,
      );
    });
  });

  group('qsoReviewFlagsOf', () {
    test('a correct unmarked row needs no review', () {
      final flags = qsoReviewFlagsOf(_qso());
      expect(flags, isA<QsoReviewFlags>());

      expect(flags.hasError, isFalse);
      expect(flags.isMarked, isFalse);
      expect(flags.needsReview, isFalse);
    });

    test('a wrong callsign is an error', () {
      expect(qsoReviewFlagsOf(_qso(callsign: 'A1AAB')).hasError, isTrue);
    });

    test('a wrong exchange is an error', () {
      expect(qsoReviewFlagsOf(_qso(exchange: '002')).hasError, isTrue);
    });

    test('a marked row needs review even when correct', () {
      final flags = qsoReviewFlagsOf(_qso(isMarked: true));

      expect(flags.hasError, isFalse);
      expect(flags.isMarked, isTrue);
      expect(flags.needsReview, isTrue);
    });
  });
}
