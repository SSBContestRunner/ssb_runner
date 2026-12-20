import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_entry.dart';

import 'leaderboard_ui_test_support.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('topbar entry button opens the leaderboard page', (tester) async {
    final harness = await createUiHarness();
    harness.api.fetchLeaderboardHandler = (_) async =>
        LeaderboardPage.fromJson(boardPageJson(entries: []));
    harness.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await harness.pump(
      tester,
      const Scaffold(body: Center(child: LeaderboardEntryButton())),
    );
    expect(find.byIcon(Icons.leaderboard_outlined), findsOneWidget);
    expect(find.byTooltip(en.leaderboardEntryTooltip), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardEntryButton')));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardTitle), findsOneWidget);
    expect(find.byKey(const Key('leaderboardTabRanked')), findsOneWidget);
    expect(find.text(en.leaderboardRegisterTitle), findsOneWidget);
  });
}
