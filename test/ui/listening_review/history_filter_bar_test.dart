import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/ui/listening_review/history_filter_bar.dart';

import '../../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<List<PracticeRunFilter>> pumpBar(
    WidgetTester tester, {
    required PracticeRunFilter filter,
    List<PracticeRunMonth> months = const [],
  }) async {
    final captured = <PracticeRunFilter>[];
    await pumpScopedApp(
      tester,
      Scaffold(
        body: HistoryFilterBar(
          filter: filter,
          months: months,
          onChanged: captured.add,
        ),
      ),
    );
    await tester.pump();
    return captured;
  }

  DropdownButton<String> menu(WidgetTester tester, int index) => tester
      .widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
      .elementAt(index);

  testWidgets('the month menu selects and clears a month', (tester) async {
    final captured = await pumpBar(
      tester,
      filter: PracticeRunFilter.all,
      months: const [PracticeRunMonth(2026, 11)],
    );

    await tester.tap(find.byType(DropdownButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026-11').last);
    await tester.pumpAndSettle();

    expect(captured.single.month, const PracticeRunMonth(2026, 11));
  });

  testWidgets('the month menu clears an unknown month value', (tester) async {
    final captured = await pumpBar(
      tester,
      filter: const PracticeRunFilter(month: PracticeRunMonth(2026, 11)),
      months: const [PracticeRunMonth(2026, 11)],
    );

    menu(tester, 0).onChanged!('');
    await tester.pump();

    expect(captured.last.month, isNull);

    // A value that no longer exists in the catalogue clears the filter too.
    menu(tester, 0).onChanged!('2099-01');
    await tester.pump();

    expect(captured.last.month, isNull);
  });

  testWidgets('a stored month that left the catalogue falls back to all', (
    tester,
  ) async {
    await pumpBar(
      tester,
      filter: const PracticeRunFilter(month: PracticeRunMonth(2026, 11)),
    );

    expect(menu(tester, 0).value, '');
  });

  testWidgets('the contest menu selects and clears a contest', (tester) async {
    final captured = await pumpBar(tester, filter: PracticeRunFilter.all);
    final definition = ContestRegistry.all.first;

    menu(tester, 1).onChanged!(definition.id);
    await tester.pump();
    expect(captured.last.contestId, definition.id);

    menu(tester, 1).onChanged!('');
    await tester.pump();
    expect(captured.last.contestId, isNull);

    // A null selection is ignored.
    menu(tester, 1).onChanged!(null);
    await tester.pump();
    expect(captured, hasLength(2));
  });

  testWidgets('the mode menu selects and clears a mode', (tester) async {
    final captured = await pumpBar(tester, filter: PracticeRunFilter.all);

    menu(tester, 2).onChanged!('pileup');
    await tester.pump();
    expect(captured.last.modeId, 'pileup');

    menu(tester, 2).onChanged!('');
    await tester.pump();
    expect(captured.last.modeId, isNull);
  });

  testWidgets('the difficulty menu selects and clears a difficulty', (
    tester,
  ) async {
    final captured = await pumpBar(tester, filter: PracticeRunFilter.all);

    menu(tester, 3).onChanged!('advanced');
    await tester.pump();
    expect(captured.last.difficultyId, 'advanced');

    menu(tester, 3).onChanged!('');
    await tester.pump();
    expect(captured.last.difficultyId, isNull);
  });

  testWidgets('the marked-only toggle flips from both hit targets', (
    tester,
  ) async {
    final captured = await pumpBar(tester, filter: PracticeRunFilter.all);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(captured.last.markedOnly, isTrue);

    await tester.tap(find.text(l10n.filterMarkedOnly));
    await tester.pump();
    expect(captured.last.markedOnly, isTrue);
  });

  testWidgets('a checked marked-only toggle clears the filter', (tester) async {
    final captured = await pumpBar(
      tester,
      filter: const PracticeRunFilter(markedOnly: true),
    );

    await tester.tap(find.byType(Checkbox));
    await tester.pump();

    expect(captured.single.markedOnly, isFalse);
  });

  testWidgets('the reset button only shows for a narrowed filter', (
    tester,
  ) async {
    var captured = await pumpBar(tester, filter: PracticeRunFilter.all);
    expect(find.text(l10n.filterReset), findsNothing);
    expect(captured, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    captured = await pumpBar(
      tester,
      filter: const PracticeRunFilter(markedOnly: true),
    );

    expect(find.text(l10n.filterReset), findsOneWidget);
    await tester.tap(find.text(l10n.filterReset));
    await tester.pump();

    expect(captured.single, PracticeRunFilter.all);
  });
}
