import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/ui/listening_review/history_table.dart';

import '../../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  PracticeRunSummary summary({
    String runId = 'run-1',
    bool unknownStart = false,
    String? contestId = 'CQ-WPX',
    String? contestName,
    String? modeId = 'run',
    String? difficultyId = 'standard',
    int effective = 4,
    int correct = 3,
    int total = 4,
    int errors = 1,
    int marked = 2,
  }) => PracticeRunSummary(
    runId: runId,
    schedule: PracticeRunSchedule(
      startedAtUtc: unknownStart ? null : DateTime.utc(2026, 11, 10, 9, 5),
    ),
    setup: PracticeRunSetup(
      contest: PracticeRunContest(
        contestId: contestId,
        contestName: contestName,
      ),
      modeId: modeId,
      difficultyId: difficultyId,
    ),
    counts: PracticeRunCounts(
      score: QsoScoreCounts(effective: effective, correct: correct),
      records: QsoRecordCounts(total: total, errors: errors, marked: marked),
    ),
  );

  testWidgets('the header labels every column', (tester) async {
    await pumpScopedApp(tester, const Scaffold(body: HistoryTableHeader()));
    await tester.pump();

    expect(find.text(l10n.historyColumnTime), findsOneWidget);
    expect(find.text(l10n.historyColumnContest), findsOneWidget);
    expect(find.text(l10n.historyColumnMode), findsOneWidget);
    expect(find.text(l10n.historyColumnDifficulty), findsOneWidget);
    expect(find.text(l10n.historyColumnQso), findsOneWidget);
    expect(find.text(l10n.historyColumnAccuracy), findsOneWidget);
    expect(find.text(l10n.historyColumnErrors), findsOneWidget);
    expect(find.text(l10n.historyColumnMarked), findsOneWidget);
  });

  testWidgets('a desktop row shows every value and opens on tap', (
    tester,
  ) async {
    var taps = 0;
    await pumpScopedApp(
      tester,
      Scaffold(
        body: HistoryTableRow(summary: summary(), onTap: () => taps++),
      ),
    );
    await tester.pump();

    expect(find.text('4'), findsWidgets);
    expect(find.text('75.0%'), findsOneWidget);
    expect(find.text('1'), findsWidgets);
    expect(find.text('2'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);

    await tester.tap(find.byKey(const Key('historyRow_run-1')));
    await tester.pump();

    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row without marks or errors falls back to plain values', (
    tester,
  ) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: HistoryTableRow(
          summary: summary(
            unknownStart: true,
            contestId: null,
            modeId: null,
            difficultyId: null,
            effective: 0,
            correct: 0,
            total: 0,
            errors: 0,
            marked: 0,
          ),
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text(l10n.historyUnknownTime), findsOneWidget);
    expect(find.text(l10n.historyUnknownContest), findsOneWidget);
    expect(find.text(l10n.historyUnknownValue), findsNWidgets(2));
    expect(find.text('0.0%'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
  });

  testWidgets('a mobile card shows the marked count', (tester) async {
    var taps = 0;
    await pumpScopedApp(
      tester,
      Scaffold(
        body: HistoryMobileCard(summary: summary(), onTap: () => taps++),
      ),
    );
    await tester.pump();

    expect(find.text('4 QSO'), findsOneWidget);
    expect(find.text('75.0%'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(find.text(' 2'), findsOneWidget);

    await tester.tap(find.byKey(const Key('historyRow_run-1')));
    await tester.pump();

    expect(taps, 1);
  });

  testWidgets('a mobile card without marks hides the star', (tester) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: HistoryMobileCard(summary: summary(marked: 0), onTap: () {}),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.star_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
