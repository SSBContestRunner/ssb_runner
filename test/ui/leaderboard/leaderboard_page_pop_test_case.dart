import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart'
    hide LeaderboardPage;
import 'package:ssb_runner/ui/leaderboard/leaderboard_page.dart';

import 'leaderboard_ui_test_support.dart';

class _PageLauncher extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const Key('openLeaderboardPage'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const LeaderboardPage()),
          ),
          child: const Text('open-leaderboard'),
        ),
      ),
    );
  }
}

Future<void> _openRunningPage(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('openLeaderboardPage')));
  await pumpUntilFound(tester, find.byKey(const Key('leaderboardStartButton')));
  await tester.tap(find.byKey(const Key('leaderboardStartButton')));
  await pumpUntilFound(
    tester,
    find.byKey(const Key('leaderboardRunSubmitButton')),
  );
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('normal back navigation pops without confirmation', (
    tester,
  ) async {
    final harness = await createUiHarness();
    await harness.pump(tester, const _PageLauncher());
    await tester.tap(find.byKey(const Key('openLeaderboardPage')));
    await pumpUntilFound(tester, find.text(en.leaderboardRegisterTitle));
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('openLeaderboardPage')), findsOneWidget);
    expect(find.text(en.leaderboardTitle), findsNothing);
  });

  testWidgets('back during a running run asks to abandon or stay', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    configureHappyMe(harness.api);
    configureHappyTicketFlow(harness);
    await harness.pump(tester, const _PageLauncher());
    await _openRunningPage(tester);
    expect(harness.state.runState.phase, RankedRunPhase.running);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(en.leaderboardAbandonDialogTitle), findsOneWidget);
    await tester.tap(find.byKey(const Key('leaderboardAbandonStay')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('leaderboardRunSubmitButton')), findsOneWidget);
    expect(harness.api.abandonCalls, isEmpty);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    for (var index = 0; index < 20; index++) {
      if (find.text(en.leaderboardTitle).evaluate().isEmpty) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('openLeaderboardPage')), findsOneWidget);
    expect(harness.state.runState.phase, RankedRunPhase.abandoned);
    expect(harness.api.abandonCalls, hasLength(1));
    expect(find.text(en.leaderboardTitle), findsNothing);
  });

  testWidgets('failed abandon keeps the run page open with a failure', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    configureHappyMe(harness.api);
    configureHappyTicketFlow(harness);
    harness.api.abandonTicketHandler = (_, _, _) async =>
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
    await harness.pump(tester, const _PageLauncher());
    await _openRunningPage(tester);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('leaderboardRunSubmitButton')), findsOneWidget);
    expect(harness.state.runState.phase, RankedRunPhase.running);
    expect(find.text(en.leaderboardFailureOffline), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
