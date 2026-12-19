import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_detail_page.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_history_page.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_routes.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpOpen(WidgetTester tester, Key key) async {
    await tester.tap(find.byKey(key));
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<ReviewHarness> pumpLauncher(
    WidgetTester tester, {
    required void Function(BuildContext context) onOpen,
  }) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);
    useWideSurface(tester);
    await insertReviewRun(harness.database, runId: 'run-1', total: 1);
    await insertReviewQso(harness.database, runId: 'run-1');

    await pumpScopedApp(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => onOpen(context),
            child: const Text('open'),
          ),
        ),
      ),
      overrides: harness.overrides,
    );
    await tester.pump();
    return harness;
  }

  testWidgets('the history route opens the history page', (tester) async {
    final harness = await pumpLauncher(
      tester,
      onOpen: openListeningReviewHistory,
    );

    await pumpOpen(tester, const Key('open'));

    expect(find.byType(ListeningReviewHistoryPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('the detail route opens the detail page', (tester) async {
    final harness = await pumpLauncher(
      tester,
      onOpen: (context) => openListeningReviewDetail(context, runId: 'run-1'),
    );

    await pumpOpen(tester, const Key('open'));

    expect(find.byType(ListeningReviewDetailPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });

  testWidgets('the summary route stacks the detail above the history', (
    tester,
  ) async {
    final harness = await pumpLauncher(
      tester,
      onOpen: (context) =>
          openListeningReviewFromSummary(context, runId: 'run-1'),
    );

    await pumpOpen(tester, const Key('open'));

    expect(find.byType(ListeningReviewDetailPage), findsOneWidget);
    expect(
      find.byType(ListeningReviewHistoryPage, skipOffstage: false),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await harness.dispose();
  });
}
