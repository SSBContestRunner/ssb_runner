import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_star_button.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('without a provider scope the star is read-only', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: QsoMarkStarButton(
            target: QsoMarkKey(runId: 'run-1', qsoId: 1),
            appearance: (
              marked: true,
              size: 20.0,
              hitSize: 36.0,
              semanticLabelSuffix: 'K1ABC',
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);

    await tester.tap(find.byIcon(Icons.star_rounded));
    await tester.pump();

    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the overlay drives the star and the tap toggles it', (
    tester,
  ) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);

    await pumpScopedApp(
      tester,
      const Scaffold(
        body: QsoMarkStarButton(
          target: QsoMarkKey(runId: 'run-1', qsoId: 1),
          appearance: (
            marked: false,
            size: 20.0,
            hitSize: 36.0,
            semanticLabelSuffix: 'K1ABC',
          ),
        ),
      ),
      overrides: harness.overrides,
    );

    expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);
    expect(find.byType(Tooltip), findsOneWidget);

    await tester.tap(find.byIcon(Icons.star_border_rounded));
    await tester.pump();

    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(QsoMarkStarButton)),
      listen: false,
    );
    expect(
      container.read(qsoMarkOverlayProvider)[const QsoMarkKey(
        runId: 'run-1',
        qsoId: 1,
      )],
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a confirmed mark shows without a suffix label', (tester) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);

    await pumpScopedApp(
      tester,
      const Scaffold(
        body: QsoMarkStarButton(
          target: QsoMarkKey(runId: 'run-1', qsoId: 1),
          appearance: (
            marked: true,
            size: 20.0,
            hitSize: 36.0,
            semanticLabelSuffix: null,
          ),
        ),
      ),
      overrides: harness.overrides,
    );

    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing localizations fall back to English labels', (
    tester,
  ) async {
    final harness = await ReviewHarness.create(fakeMarkStore: true);
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: harness.overrides,
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                QsoMarkStarButton(
                  target: QsoMarkKey(runId: 'run-1', qsoId: 1),
                  appearance: (
                    marked: true,
                    size: 20.0,
                    hitSize: 36.0,
                    semanticLabelSuffix: null,
                  ),
                ),
                QsoMarkStarButton(
                  target: QsoMarkKey(runId: 'run-1', qsoId: 2),
                  appearance: (
                    marked: false,
                    size: 20.0,
                    hitSize: 36.0,
                    semanticLabelSuffix: null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Tooltip), findsNWidgets(2));
    final tooltips = tester
        .widgetList<Tooltip>(find.byType(Tooltip))
        .map((tip) => tip.message)
        .toList();
    expect(tooltips, ['Remove mark', 'Mark']);
  });
}
