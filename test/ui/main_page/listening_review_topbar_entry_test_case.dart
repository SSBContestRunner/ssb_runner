import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_history_page.dart';
import 'package:ssb_runner/ui/main_page/app_topbar_settings_button.dart';
import 'package:ssb_runner/ui/main_page/listening_review_topbar_entry.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../listening_review/listening_review_ui_harness.dart';

class _RunningMigration extends ListeningReviewMigrationNotifier {
  @override
  ListeningReviewMigrationState build() => const ListeningReviewMigrationState(
    phase: ListeningReviewMigrationPhase.running,
    processed: 1,
    total: 2,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the compact entry opens the history while idle', (tester) async {
    final harness = await ReviewHarness.create();
    await pumpScopedApp(
      tester,
      const Scaffold(body: ListeningReviewTopbarEntry(compact: true)),
      overrides: harness.overrides,
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('listeningReviewTopbarButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ListeningReviewHistoryPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await harness.dispose();
  });

  testWidgets('the entry is disabled with a reason while a run is active', (
    tester,
  ) async {
    final harness = await ReviewHarness.create();
    harness.manager.pushPhase(ContestSessionPhase.running);
    await pumpScopedApp(
      tester,
      const Scaffold(body: ListeningReviewTopbarEntry(compact: true)),
      overrides: harness.overrides,
    );
    await tester.pump();
    await tester.pump();

    final button = tester.widget<IconButton>(
      find.byKey(const Key('listeningReviewTopbarButton')),
    );
    expect(button.onPressed, isNull);
    expect(button.tooltip, isNotEmpty);
    expect(tester.takeException(), isNull);
    await harness.dispose();
  });

  testWidgets('the full entry explains why it is disabled', (tester) async {
    final harness = await ReviewHarness.create();
    harness.manager.pushPhase(ContestSessionPhase.running);
    await pumpScopedApp(
      tester,
      const Scaffold(body: ListeningReviewTopbarEntry(compact: false)),
      overrides: harness.overrides,
    );
    await tester.pump();
    await tester.pump();

    final button = tester.widget<FilledButton>(
      find.byKey(const Key('listeningReviewTopbarButton')),
    );
    expect(button.onPressed, isNull);
    expect(
      find.byTooltip(
        'Listening review is unavailable while a session is active.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await harness.dispose();
  });

  testWidgets('the full entry opens history and shows migration progress', (
    tester,
  ) async {
    final harness = await ReviewHarness.create();
    await pumpScopedApp(
      tester,
      const Scaffold(body: ListeningReviewTopbarEntry(compact: false)),
      overrides: [
        ...harness.overrides,
        listeningReviewMigrationProvider.overrideWith(_RunningMigration.new),
      ],
    );
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byKey(const Key('listeningReviewTopbarButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ListeningReviewHistoryPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await harness.dispose();
  });

  testWidgets('the settings button opens the settings sheet', (tester) async {
    final harness = await ReviewHarness.create();
    await pumpScopedApp(
      tester,
      Scaffold(body: AppTopbarSettingsButton(key: UniqueKey())),
      overrides: harness.overrides,
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SettingsSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
    await harness.dispose();
  });
}
