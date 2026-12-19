import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';

void main() {
  group('PracticeRunMonth', () {
    test('utcRange covers the local calendar month half-open', () {
      final range = const PracticeRunMonth(2026, 11).utcRange();
      final start = DateTime(2026, 11).toUtc();
      final end = DateTime(2026, 12).toUtc();

      expect(range.startMs, start.millisecondsSinceEpoch);
      expect(range.endMs, end.millisecondsSinceEpoch);
    });

    test('december rolls into the next year', () {
      final range = const PracticeRunMonth(2026, 12).utcRange();

      expect(range.endMs, DateTime(2027).toUtc().millisecondsSinceEpoch);
    });

    test('value equality and toString', () {
      expect(const PracticeRunMonth(2026, 3), const PracticeRunMonth(2026, 3));
      expect(
        const PracticeRunMonth(2026, 3).hashCode,
        const PracticeRunMonth(2026, 3).hashCode,
      );
      expect(
        const PracticeRunMonth(2026, 3),
        isNot(const PracticeRunMonth(2026, 4)),
      );
      expect(const PracticeRunMonth(2026, 3).toString(), '2026-03');
    });
  });

  group('PracticeRunCriteria', () {
    test('an unset criteria is empty', () {
      expect(const PracticeRunCriteria().isEmpty, isTrue);
      expect(const PracticeRunCriteria(contestId: 'CQ-WPX').isEmpty, isFalse);
      expect(const PracticeRunCriteria(modeId: 'run').isEmpty, isFalse);
      expect(
        const PracticeRunCriteria(difficultyId: 'standard').isEmpty,
        isFalse,
      );
    });

    test('value equality', () {
      expect(
        const PracticeRunCriteria(contestId: 'CQ-WPX'),
        const PracticeRunCriteria(contestId: 'CQ-WPX'),
      );
      expect(
        const PracticeRunCriteria(contestId: 'CQ-WPX').hashCode,
        const PracticeRunCriteria(contestId: 'CQ-WPX').hashCode,
      );
      expect(
        const PracticeRunCriteria(contestId: 'CQ-WPX'),
        isNot(const PracticeRunCriteria(contestId: 'ARRL-DX')),
      );
    });
  });

  group('PracticeRunFilter', () {
    test('the default filter is empty and projects null ids', () {
      expect(PracticeRunFilter.all.isEmpty, isTrue);
      expect(PracticeRunFilter.all.contestId, isNull);
      expect(PracticeRunFilter.all.modeId, isNull);
      expect(PracticeRunFilter.all.difficultyId, isNull);
    });

    test('ids are projected from the criteria', () {
      const filter = PracticeRunFilter(
        criteria: PracticeRunCriteria(
          contestId: 'CQ-WPX',
          modeId: 'run',
          difficultyId: 'standard',
        ),
      );

      expect(filter.contestId, 'CQ-WPX');
      expect(filter.modeId, 'run');
      expect(filter.difficultyId, 'standard');
      expect(filter.isEmpty, isFalse);
    });

    test('a month or the marked-only switch also makes it non-empty', () {
      expect(
        const PracticeRunFilter(month: PracticeRunMonth(2026, 11)).isEmpty,
        isFalse,
      );
      expect(const PracticeRunFilter(markedOnly: true).isEmpty, isFalse);
    });

    test('copyWith replaces what it is given', () {
      const base = PracticeRunFilter(
        month: PracticeRunMonth(2026, 11),
        markedOnly: true,
      );

      final next = base.copyWith(
        month: const PracticeRunMonth(2026, 12),
        criteria: const PracticeRunCriteria(contestId: 'CQ-WPX'),
        markedOnly: false,
      );

      expect(next.month, const PracticeRunMonth(2026, 12));
      expect(next.contestId, 'CQ-WPX');
      expect(next.markedOnly, isFalse);
    });

    test('copyWith keeps the previous values by default', () {
      const base = PracticeRunFilter(
        month: PracticeRunMonth(2026, 11),
        markedOnly: true,
      );

      expect(base.copyWith().month, base.month);
      expect(base.copyWith().markedOnly, isTrue);
    });

    test('clearMonth drops the month', () {
      const base = PracticeRunFilter(month: PracticeRunMonth(2026, 11));

      expect(base.copyWith(clearMonth: true).month, isNull);
    });

    test('value equality', () {
      const filter = PracticeRunFilter(
        month: PracticeRunMonth(2026, 11),
        criteria: PracticeRunCriteria(contestId: 'CQ-WPX'),
        markedOnly: true,
      );

      expect(
        filter,
        const PracticeRunFilter(
          month: PracticeRunMonth(2026, 11),
          criteria: PracticeRunCriteria(contestId: 'CQ-WPX'),
          markedOnly: true,
        ),
      );
      expect(
        filter.hashCode,
        const PracticeRunFilter(
          month: PracticeRunMonth(2026, 11),
          criteria: PracticeRunCriteria(contestId: 'CQ-WPX'),
          markedOnly: true,
        ).hashCode,
      );
      expect(filter, isNot(PracticeRunFilter.all));
    });
  });

  group('PracticeRunCursor', () {
    test('keeps the raw start and run id', () {
      const cursor = PracticeRunCursor(startedAtUtc: 42, runId: 'run-1');

      expect(cursor.startedAtUtc, 42);
      expect(cursor.runId, 'run-1');
    });
  });
}
