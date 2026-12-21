import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/detail_qso_table.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  List<QsoResult> rows() => [
    reviewRow(),
    reviewRow(
      id: 2,
      call: 'K2XYZ',
      correctCall: 'K2XYZ',
      callCorrect: true,
      exchange: '005',
      correctExchange: '006',
    ),
    reviewRow(
      id: 3,
      call: 'K3AAA',
      correctCall: 'K3AAA',
      callCorrect: true,
      exchange: '003',
      correctExchange: '004',
    ),
    reviewRow(
      id: 4,
      call: 'K4BBB',
      correctCall: 'K4BBB',
      callCorrect: true,
      exchangeCorrect: true,
    ),
    reviewRow(
      id: 6,
      call: 'K6DDD',
      correctCall: 'K6EEE',
      exchangeCorrect: true,
    ),
    reviewRow(
      id: 5,
      replayable: false,
      call: 'K5CCC',
      correctCall: 'K5CCC',
      callCorrect: true,
      exchangeCorrect: true,
    ),
  ];

  Future<List<QsoResult>> pumpTable(
    WidgetTester tester, {
    required ReviewHarness harness,
    double width = 1000,
  }) async {
    final played = <QsoResult>[];
    await pumpScopedApp(
      tester,
      Scaffold(
        body: SizedBox(
          width: width,
          height: 500,
          child: DetailQsoTable(
            rows: rows(),
            playback: (content: ReplayContent.both, contestId: 'CQ-WPX'),
            onPlay: played.add,
          ),
        ),
      ),
      overrides: harness.overrides,
    );
    await tester.pump();
    return played;
  }

  testWidgets('every row renders its header, values and result', (
    tester,
  ) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);

    await pumpTable(tester, harness: harness);

    expect(find.text(l10n.detailColumnMark), findsOneWidget);
    expect(find.text(l10n.detailColumnUtc), findsOneWidget);
    expect(find.text(l10n.detailColumnHeardCall), findsOneWidget);
    expect(find.text(l10n.detailColumnCorrectCall), findsOneWidget);
    expect(find.text(l10n.detailColumnExchange), findsOneWidget);
    expect(find.text(l10n.detailColumnResult), findsOneWidget);
    expect(find.text(l10n.detailColumnReplay), findsOneWidget);

    expect(
      find.text(
        '${l10n.detailResultCallError} · ${l10n.detailResultExchangeError}',
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.detailResultCallError), findsOneWidget);
    expect(find.text(l10n.detailResultExchangeError), findsNWidgets(2));
    expect(find.text(l10n.detailResultCorrect), findsNWidgets(2));
    expect(find.text('002 → 002'), findsOneWidget);
    expect(find.byIcon(Icons.volume_off_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow table scrolls horizontally at a minimum width', (
    tester,
  ) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);

    await pumpTable(tester, harness: harness, width: 600);

    expect(find.byKey(const Key('detailQsoList')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the replay button plays and stops the row', (tester) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);
    final played = await pumpTable(tester, harness: harness);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('detailRow_1')),
        matching: find.byType(InkResponse),
      ),
    );
    await tester.pump();

    expect(played.single.id, 1);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DetailQsoTable)),
      listen: false,
    );
    container
        .read(qsoVoiceReplayProvider.notifier)
        .playReview(
          QsoVoiceReplayTarget(
            key: QsoVoiceReplayKey(
              runId: 'run-1',
              qsoId: 1,
              content: ReplayContent.both,
              call: rows().first.correctCall,
            ),
            row: rows().first,
            contestId: 'CQ-WPX',
          ),
        );
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump();
    }

    expect(
      find.descendant(
        of: find.byKey(const Key('detailRow_1')),
        matching: find.byIcon(Icons.stop_rounded),
      ),
      findsOneWidget,
    );

    container.read(qsoVoiceReplayProvider.notifier).stop();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unavailable row ignores taps', (tester) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);
    final played = await pumpTable(tester, harness: harness);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('detailRow_5')),
        matching: find.byType(InkResponse),
      ),
    );
    await tester.pump();

    expect(played, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
