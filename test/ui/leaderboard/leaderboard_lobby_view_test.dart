import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_lobby_view.dart';

import 'leaderboard_ui_test_support.dart';

Future<LeaderboardUiHarness> _signedInLobby(
  WidgetTester tester, {
  LeaderboardMe? me,
}) async {
  final harness = await createUiHarness();
  signInNative(harness, me: me);
  await harness.state.account.refresh();
  await harness.pump(
    tester,
    const Scaffold(body: SingleChildScrollView(child: LeaderboardLobbyView())),
  );
  return harness;
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('shows quota, accepted consent and starts with a ticket', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    configureHappyTicketFlow(harness);
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(find.text(en.leaderboardHonestyNotice), findsOneWidget);
    expect(find.text(en.leaderboardLobbyIntro), findsOneWidget);
    expect(find.text(en.leaderboardQuotaLine(3, 3)), findsOneWidget);
    expect(find.text(en.leaderboardQuotaResets('00:00 UTC')), findsOneWidget);
    expect(
      find.text(en.leaderboardConsentAccepted(kConsentVersion)),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('leaderboardStartButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('issueTicket'));
    expect(harness.state.runState.phase, RankedRunPhase.running);
  });

  testWidgets('requires consent before enabling the start action', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness, me: testMe(consentVersion: null));
    await harness.state.account.refresh();
    harness.api.acceptConsentHandler = (_) async => const LeaderboardConsent(
      consentVersion: kConsentVersion,
      consentedAt: 1767225600000,
    );
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(find.text(en.leaderboardConsentTitle), findsOneWidget);
    expect(find.text(en.leaderboardConsentBody), findsOneWidget);
    expect(find.text(en.leaderboardConsentRequired), findsOneWidget);
    final startButton = find.byKey(const Key('leaderboardStartButton'));
    expect(tester.widget<FilledButton>(startButton).onPressed, isNull);

    await tester.tap(find.byKey(const Key('leaderboardConsentButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('acceptConsent'));
    expect(
      find.text(en.leaderboardConsentAccepted(kConsentVersion)),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(startButton).onPressed, isNotNull);
  });

  testWidgets('shows the quota exhausted warning and disables start', (
    tester,
  ) async {
    await _signedInLobby(tester, me: testMe(quotaUsed: 3));
    expect(find.text(en.leaderboardQuotaLine(0, 3)), findsOneWidget);
    expect(find.text(en.leaderboardFailureQuota), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('leaderboardStartButton')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('displays account failures in the lobby', (tester) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    harness.api.getMeHandler = () async =>
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
    await harness.state.account.refresh();
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(find.text(en.leaderboardFailureOffline), findsOneWidget);
  });

  testWidgets('resumes an open ticket without issuing a new one', (
    tester,
  ) async {
    final pack = testPack();
    final ticket = testTicket(pack: pack);
    final harness = await createUiHarness();
    signInNative(harness, me: testMe(currentTicket: testTicketJson(pack)));
    await harness.state.account.refresh();
    harness.api.startTicketHandler = (_) async =>
        testStartResult(ticket: ticket);
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(
      find.byKey(const Key('leaderboardResumeTicketButton')),
      findsOneWidget,
    );
    expect(find.text(en.leaderboardInterruptedWarning), findsNothing);

    await tester.tap(find.byKey(const Key('leaderboardResumeTicketButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('issueTicket')));
    expect(harness.api.startedTicketIds, contains(ticket.ticketId));
    expect(harness.state.runState.phase, RankedRunPhase.running);
  });

  testWidgets('flags a started ticket as interrupted before entering it', (
    tester,
  ) async {
    final pack = testPack();
    final harness = await createUiHarness();
    signInNative(
      harness,
      me: testMe(
        currentTicket: testTicketJson(
          pack,
          overrides: const {'startedAt': testStartedAt, 'status': 'open'},
        ),
      ),
    );
    await harness.state.account.refresh();
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(find.text(en.leaderboardInterruptedWarning), findsOneWidget);
    await tester.tap(find.byKey(const Key('leaderboardResumeTicketButton')));
    await tester.pumpAndSettle();
    expect(harness.state.runState.phase, RankedRunPhase.interrupted);
    expect(harness.api.calls, isNot(contains('startTicket')));
  });

  testWidgets('pending deletion restricts the lobby to cancelling it', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    harness.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
      status: 'pending_deletion',
      purgeAfter: 1767825600000,
    );
    await harness.state.account.deleteMe('CODE');
    harness.api.cancelDeletionHandler = (recoveryCode, playerId) async {
      expect(recoveryCode, 'CODE');
      expect(playerId, isNull);
      return const LeaderboardCancelDeletionResult(status: 'active');
    };
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(find.text(en.leaderboardPendingDeletion), findsOneWidget);
    expect(find.byKey(const Key('leaderboardStartButton')), findsNothing);

    await tester.tap(find.byKey(const Key('leaderboardCancelDeletionButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('cancelDeletion')));

    await tester.tap(find.byKey(const Key('leaderboardCancelDeletionButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('cancelDeletion'));
    expect(harness.state.accountState.pendingDeletion, isFalse);
    expect(find.byKey(const Key('leaderboardStartButton')), findsOneWidget);
  });

  testWidgets('pending deletion failure is displayed on the card', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    harness.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
      status: 'pending_deletion',
      purgeAfter: 1767825600000,
    );
    await harness.state.account.deleteMe('CODE');
    harness.api.cancelDeletionHandler = (_, _) async =>
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    await tester.tap(find.byKey(const Key('leaderboardCancelDeletionButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardFailureOffline), findsOneWidget);
    expect(harness.state.accountState.pendingDeletion, isTrue);
  });

  testWidgets('shows a placeholder while the account is not loaded', (
    tester,
  ) async {
    final harness = await createUiHarness();
    await harness.pump(tester, const Scaffold(body: LeaderboardLobbyView()));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
    testWidgets(
      'signed-in lobby fits a narrow phone (${locale.languageCode})',
      (tester) async {
        final harness = await createUiHarness();
        signInNative(harness, me: testMe(consentVersion: null));
        await harness.state.account.refresh();
        await harness.pump(
          tester,
          const Scaffold(body: LeaderboardLobbyView()),
          locale: locale,
          textScale: 1.3,
          size: const Size(372, 700),
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('leaderboardStartButton')), findsOneWidget);
      },
    );
  }
}
