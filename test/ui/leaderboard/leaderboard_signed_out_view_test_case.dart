import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_signed_out_view.dart';

import 'leaderboard_ui_test_support.dart';

void main() {
  testWidgets('validates callsign and registers with normalized value', (
    tester,
  ) async {
    final harness = await createUiHarness();
    configureRegistration(harness.api, token: 'token-1');
    configureHappyMe(harness.api);
    await harness.pump(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: LeaderboardSignedOutView(key: UniqueKey()),
        ),
      ),
    );
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.leaderboardRegisterTitle), findsOneWidget);
    expect(find.text(l10n.leaderboardRecoverTitle), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('leaderboardRegisterCallsign')),
      'a!',
    );
    await tester.tap(find.byKey(const Key('leaderboardRegisterButton')));
    await tester.pump();
    expect(find.text(l10n.leaderboardCallsignInvalid), findsOneWidget);
    expect(harness.api.calls, isEmpty);

    await tester.enterText(
      find.byKey(const Key('leaderboardRegisterCallsign')),
      ' bi1qjq ',
    );
    await tester.tap(find.byKey(const Key('leaderboardRegisterButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('fetchChallenge'));
    expect(harness.api.registerRequests.single.callsign, 'BI1QJQ');
    expect(harness.state.accountState.isSignedIn, isTrue);
    expect(find.text(l10n.leaderboardCallsignInvalid), findsNothing);
  });

  testWidgets('shows registration failure from the account controller', (
    tester,
  ) async {
    final harness = await createUiHarness();
    harness.api.fetchChallengeHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 429,
          code: LeaderboardErrorCodes.rateLimited,
          details: LeaderboardApiFailureDetails(retryAfterSeconds: 9),
        );
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardSignedOutView()),
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardRegisterCallsign')),
      'BI1QJQ',
    );
    await tester.tap(find.byKey(const Key('leaderboardRegisterButton')));
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.leaderboardFailureRateLimited(9)), findsOneWidget);
    expect(harness.state.accountState.isSignedIn, isFalse);
  });

  testWidgets('recovers an account with player id and recovery code', (
    tester,
  ) async {
    final harness = await createUiHarness();
    configureHappyMe(harness.api);
    harness.api.recoverHandler = (playerId, recoveryCode) async {
      expect(playerId, 'pl_player');
      expect(recoveryCode, 'CODE-1');
      return const LeaderboardAuthResult(
        playerId: 'pl_player',
        publicId: 'pb_public',
        recoveryCode: 'NEW-CODE',
        token: 'token-2',
      );
    };
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardSignedOutView()),
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoverPlayerId')),
      ' pl_player ',
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoverCode')),
      ' CODE-1 ',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoverButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('recover'));
    expect(harness.state.accountState.isSignedIn, isTrue);
    expect(harness.state.accountState.recoveryInfo?.recoveryCode, 'NEW-CODE');
  });

  testWidgets('web endpoint shows the isolated registration page instead', (
    tester,
  ) async {
    final harness = await createUiHarness(web: true);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardSignedOutView()),
    );
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.leaderboardOpenWebRegister), findsOneWidget);
    expect(find.text(l10n.leaderboardRegisterTurnstileHint), findsOneWidget);
    expect(find.byKey(const Key('leaderboardWebRegisterUrl')), findsOneWidget);
    expect(find.byKey(const Key('leaderboardRegisterButton')), findsNothing);
    expect(find.text(l10n.leaderboardRecoverTitle), findsOneWidget);
  });

  for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
    testWidgets(
      'signed-out view fits a narrow phone with large text (${locale.languageCode})',
      (tester) async {
        final harness = await createUiHarness();
        await harness.pump(
          tester,
          const Scaffold(body: LeaderboardSignedOutView()),
          locale: locale,
          textScale: 1.3,
          size: const Size(372, 700),
        );
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('leaderboardRecoverButton')),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('null endpoint renders the native form without throwing', (
    tester,
  ) async {
    simulateUnconfiguredNativeEndpoint();
    final harness = await createUiHarness(unconfiguredEndpoint: true);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardSignedOutView()),
    );
    expect(tester.takeException(), isNull);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.leaderboardRegisterTitle), findsOneWidget);
    expect(find.byKey(const Key('leaderboardRegisterButton')), findsOneWidget);
    expect(find.byKey(const Key('leaderboardWebRegisterUrl')), findsNothing);
    expect(find.byKey(const Key('leaderboardRecoverButton')), findsOneWidget);
  });
}
