import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/detail_controls_bar.dart';
import 'package:ssb_runner/ui/listening_review/detail_row_filter.dart';
import 'package:ssb_runner/ui/listening_review/detail_run_info.dart';
import 'package:ssb_runner/ui/listening_review/detail_top_bar.dart';

import '../../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> pumpWide(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpScopedApp(tester, child);
    await tester.pump();
  }

  Future<void> pumpNarrow(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpScopedApp(tester, child);
    await tester.pump();
  }

  PracticeRunEntry entry({
    String? contestId = 'CQ-WPX',
    String? contestName = 'CQ WPX',
    String? modeId = 'run',
    String? difficultyId = 'standard',
    PracticeRunSource source = PracticeRunSource.review,
  }) => PracticeRunEntry(
    summary: PracticeRunSummary(
      runId: 'run-1',
      schedule: const PracticeRunSchedule(),
      setup: PracticeRunSetup(
        contest: PracticeRunContest(
          contestId: contestId,
          contestName: contestName,
        ),
        modeId: modeId,
        difficultyId: difficultyId,
        source: source,
      ),
      counts: const PracticeRunCounts(),
    ),
  );

  test('the filter counts answer for every tab', () {
    const counts = DetailFilterCounts({
      DetailRowFilter.all: 5,
      DetailRowFilter.review: 3,
      DetailRowFilter.marked: 2,
      DetailRowFilter.errors: 1,
      DetailRowFilter.correct: 4,
    });

    expect(counts.forFilter(DetailRowFilter.all), 5);
    expect(counts.forFilter(DetailRowFilter.review), 3);
    expect(counts.forFilter(DetailRowFilter.marked), 2);
    expect(counts.forFilter(DetailRowFilter.errors), 1);
    expect(counts.forFilter(DetailRowFilter.correct), 4);
  });

  testWidgets('the top bar walks to the neighbouring runs', (tester) async {
    var back = 0;
    var earlier = 0;
    var newer = 0;
    await pumpScopedApp(
      tester,
      Scaffold(
        body: DetailTopBar(
          timeLabel: '2026-11-10 09:05',
          navigation: DetailNavigation(
            earlier: 'run-0',
            newer: 'run-2',
            onEarlier: () => earlier++,
            onNewer: () => newer++,
          ),
          onBack: () => back++,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('2026-11-10 09:05'), findsOneWidget);
    expect(find.text(l10n.listeningReviewTitle), findsOneWidget);

    await tester.tap(find.byKey(const Key('detailBackButton')));
    await tester.tap(find.byKey(const Key('previousRunButton')));
    await tester.tap(find.byKey(const Key('nextRunButton')));
    await tester.pump();

    expect(back, 1);
    expect(earlier, 1);
    expect(newer, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the top bar disables missing neighbours', (tester) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: DetailTopBar(
          timeLabel: '',
          navigation: const DetailNavigation(
            earlier: null,
            newer: null,
            onEarlier: null,
            onNewer: null,
          ),
          onBack: () {},
        ),
      ),
    );
    await tester.pump();

    final previous = tester.widget<OutlinedButton>(
      find.descendant(
        of: find.byKey(const Key('previousRunButton')),
        matching: find.byType(OutlinedButton),
      ),
    );
    final next = tester.widget<OutlinedButton>(
      find.descendant(
        of: find.byKey(const Key('nextRunButton')),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(previous.onPressed, isNull);
    expect(next.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the run info lists duplicates, corrections and legacy rows', (
    tester,
  ) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: DetailRunInfo(
          entry: entry(source: PracticeRunSource.qso),
          counts: const PracticeRunCounts(
            score: QsoScoreCounts(effective: 4, correct: 3),
            records: QsoRecordCounts(total: 6, errors: 2, marked: 1),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(l10n.detailQsoWithDuplicates(4, 6)), findsOneWidget);
    expect(find.text(l10n.detailCorrections(2)), findsOneWidget);
    expect(find.text(l10n.detailLegacySummary), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the run info falls back for unknown metadata', (tester) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: DetailRunInfo(
          entry: entry(
            contestId: '',
            contestName: null,
            modeId: 'nope',
            difficultyId: null,
          ),
          counts: const PracticeRunCounts(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(l10n.detailQsoCount(0)), findsOneWidget);
    expect(find.text(l10n.detailCorrections(0)), findsNothing);
    expect(find.text(l10n.detailLegacySummary), findsNothing);
    expect(
      find.text(' · ${l10n.historyUnknownValue} · ${l10n.historyUnknownValue}'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the run info names a fully unknown run', (tester) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: DetailRunInfo(
          entry: entry(
            contestId: null,
            contestName: null,
            modeId: null,
            difficultyId: 'nope',
          ),
          counts: const PracticeRunCounts(),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.text(
        '${l10n.historyUnknownContest} · ${l10n.historyUnknownValue} · '
        '${l10n.historyUnknownValue}',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the run info resolves the known labels', (tester) async {
    await pumpScopedApp(
      tester,
      Scaffold(
        body: DetailRunInfo(entry: entry(), counts: const PracticeRunCounts()),
      ),
    );
    await tester.pump();

    expect(
      find.text(
        'CQ WPX · ${l10n.trainingModeLabelById('run')} · '
        '${l10n.trainingDifficultyLabelById('standard')}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the controls bar reports every tab, content and blind action', (
    tester,
  ) async {
    final filters = <DetailRowFilter>[];
    final contents = <ReplayContent>[];
    var blind = 0;
    await pumpWide(
      tester,
      Scaffold(
        body: DetailControlsBar(
          state: DetailControlsState(
            filter: DetailRowFilter.all,
            counts: const DetailFilterCounts({
              DetailRowFilter.all: 5,
              DetailRowFilter.review: 3,
              DetailRowFilter.marked: 2,
              DetailRowFilter.errors: 1,
              DetailRowFilter.correct: 4,
            }),
            content: ReplayContent.both,
            blind: BlindActionState(
              enabled: true,
              reason: l10n.blindReviewTitle,
            ),
          ),
          actions: DetailControlsActions(
            onFilterChanged: filters.add,
            onContentChanged: contents.add,
            onBlind: () => blind++,
          ),
        ),
      ),
    );

    expect(find.text(l10n.detailFilterAll), findsOneWidget);
    expect(find.text(l10n.detailFilterReview), findsOneWidget);
    expect(find.text(l10n.detailFilterMarked), findsOneWidget);
    expect(find.text(l10n.detailFilterErrors), findsOneWidget);
    expect(find.text(l10n.detailFilterCorrect), findsOneWidget);

    await tester.tap(find.text(l10n.detailFilterMarked));
    await tester.pump();
    expect(filters, [DetailRowFilter.marked]);

    final dropdown = tester.widget<DropdownButton<ReplayContent>>(
      find.byKey(const Key('replayContentDropdown')),
    );
    dropdown.onChanged!(ReplayContent.exchangeOnly);
    await tester.pump();
    expect(contents, [ReplayContent.exchangeOnly]);

    await tester.tap(find.byKey(const Key('blindReviewButton')));
    await tester.pump();
    expect(blind, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow top bar stacks the run navigation', (tester) async {
    var back = 0;
    var earlier = 0;
    var newer = 0;
    await pumpNarrow(
      tester,
      Scaffold(
        body: DetailTopBar(
          timeLabel: '2026-11-10 09:05',
          navigation: DetailNavigation(
            earlier: 'run-0',
            newer: 'run-2',
            onEarlier: () => earlier++,
            onNewer: () => newer++,
          ),
          onBack: () => back++,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('detailBackButton')));
    await tester.tap(find.byKey(const Key('previousRunButton')));
    await tester.tap(find.byKey(const Key('nextRunButton')));
    await tester.pump();

    expect(back, 1);
    expect(earlier, 1);
    expect(newer, 1);
    expect(find.text('2026-11-10 09:05'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow controls bar stacks the actions', (tester) async {
    var blind = 0;
    await pumpNarrow(
      tester,
      Scaffold(
        body: DetailControlsBar(
          state: DetailControlsState(
            filter: DetailRowFilter.all,
            counts: const DetailFilterCounts({
              DetailRowFilter.all: 5,
              DetailRowFilter.review: 3,
              DetailRowFilter.marked: 2,
              DetailRowFilter.errors: 1,
              DetailRowFilter.correct: 4,
            }),
            content: ReplayContent.both,
            blind: BlindActionState(
              enabled: true,
              reason: l10n.blindReviewTitle,
            ),
          ),
          actions: DetailControlsActions(
            onFilterChanged: (_) {},
            onContentChanged: (_) {},
            onBlind: () => blind++,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('blindReviewButton')));
    await tester.pump();

    expect(blind, 1);
    expect(find.text(l10n.detailFilterAll), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a disabled blind action explains why', (tester) async {
    var blind = 0;
    await pumpWide(
      tester,
      Scaffold(
        body: DetailControlsBar(
          state: DetailControlsState(
            filter: DetailRowFilter.errors,
            counts: const DetailFilterCounts({
              DetailRowFilter.all: 0,
              DetailRowFilter.review: 0,
              DetailRowFilter.marked: 0,
              DetailRowFilter.errors: 0,
              DetailRowFilter.correct: 0,
            }),
            content: ReplayContent.callOnly,
            blind: BlindActionState(
              enabled: false,
              reason: l10n.blindNoReplayable,
            ),
          ),
          actions: DetailControlsActions(
            onFilterChanged: (_) {},
            onContentChanged: (_) {},
            onBlind: () => blind++,
          ),
        ),
      ),
    );

    final button = tester.widget<FilledButton>(
      find.byKey(const Key('blindReviewButton')),
    );
    expect(button.onPressed, isNull);
    expect(find.text(l10n.replayContentCallOnly), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindReviewButton')));
    await tester.pump();
    expect(blind, 0);
    expect(tester.takeException(), isNull);
  });
}
