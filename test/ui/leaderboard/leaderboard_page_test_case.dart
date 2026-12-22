import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_models.dart'
    as board
    show LeaderboardPage;
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart'
    hide LeaderboardPage;
import 'package:ssb_runner/ui/leaderboard/leaderboard_page.dart';

import 'leaderboard_ui_test_support.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('runs the ranked flow from lobby through result and back', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    configureHappyMe(harness.api);
    configureHappyTicketFlow(harness);
    await harness.pump(tester, const LeaderboardPage());
    await pumpUntilFound(
      tester,
      find.byKey(const Key('leaderboardStartButton')),
    );
    expect(find.text(en.leaderboardTitle), findsOneWidget);
    expect(find.text(en.leaderboardTabRanked), findsOneWidget);
    expect(find.text(en.leaderboardTabBoard), findsOneWidget);
    expect(find.text(en.leaderboardTabAccount), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardStartButton')));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('leaderboardRunSubmitButton')),
    );
    expect(harness.state.runState.phase, RankedRunPhase.running);
    expect(find.text(en.leaderboardRunTitle), findsOneWidget);

    final anchor = harness.state.runState.anchor!;
    harness.clock.value = anchor.localAnchorMs + kDurationMs;
    await pumpUntilFound(
      tester,
      find.byKey(const Key('leaderboardResultHideButton')),
    );
    expect(find.text(en.leaderboardResultVerified), findsOneWidget);
    expect(find.text('${en.leaderboardResultScore}: 12'), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardResultCloseButton')));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('leaderboardStartButton')),
    );
    expect(harness.state.runState.phase, RankedRunPhase.idle);
    expect(find.text(en.leaderboardLobbyIntro), findsOneWidget);
  });

  testWidgets('signed-out page navigates across board and account tabs', (
    tester,
  ) async {
    final harness = await createUiHarness();
    harness.api.fetchLeaderboardHandler = (_) async =>
        board.LeaderboardPage.fromJson(boardPageJson(entries: []));
    harness.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await harness.pump(tester, const LeaderboardPage());
    await pumpUntilFound(tester, find.text(en.leaderboardRegisterTitle));

    await tester.tap(find.byKey(const Key('leaderboardTabBoard')));
    await pumpUntilFound(tester, find.text(en.leaderboardEmpty));
    expect(find.text(en.leaderboardRunsTitle), findsOneWidget);
    expect(find.byKey(const Key('leaderboardRefreshButton')), findsOneWidget);
    expect(find.text(en.leaderboardMineSignIn), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardTabAccount')));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardRegisterTitle), findsOneWidget);
    expect(find.text(en.leaderboardRecoverTitle), findsOneWidget);
  });

  for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
    testWidgets(
      'leaderboard page tabs fit a narrow phone (${locale.languageCode})',
      (tester) async {
        final harness = await createUiHarness();
        await harness.pump(
          tester,
          const LeaderboardPage(),
          locale: locale,
          textScale: 1.3,
          size: const Size(372, 700),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('leaderboardEntryButton')), findsNothing);
        expect(find.byKey(const Key('leaderboardTabRanked')), findsOneWidget);
      },
    );
  }

  testWidgets('unconfigured native endpoint shows a fail-closed page', (
    tester,
  ) async {
    simulateUnconfiguredNativeEndpoint();
    final harness = await createUiHarness(unconfiguredEndpoint: true);
    await harness.pump(tester, const LeaderboardPage());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(en.leaderboardTitle), findsOneWidget);
    expect(find.text(en.leaderboardFailureNotConfigured), findsOneWidget);
    expect(find.byType(TabBarView), findsNothing);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byKey(const Key('leaderboardTabRanked')), findsNothing);
    expect(find.byKey(const Key('leaderboardTabBoard')), findsNothing);
    expect(find.byKey(const Key('leaderboardTabAccount')), findsNothing);
    expect(harness.api.calls, isEmpty);
  });

  for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
    testWidgets(
      'unconfigured leaderboard page fits a narrow phone (${locale.languageCode})',
      (tester) async {
        simulateUnconfiguredNativeEndpoint();
        final harness = await createUiHarness(unconfiguredEndpoint: true);
        await harness.pump(
          tester,
          const LeaderboardPage(),
          locale: locale,
          textScale: 1.3,
          size: const Size(372, 700),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final l10n = lookupAppLocalizations(locale);
        expect(find.text(l10n.leaderboardFailureNotConfigured), findsOneWidget);
        expect(find.byType(TabBarView), findsNothing);
      },
    );
  }
}
