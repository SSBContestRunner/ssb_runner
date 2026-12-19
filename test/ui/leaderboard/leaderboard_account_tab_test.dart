import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_account_tab.dart';

import 'leaderboard_ui_test_support.dart';

Future<LeaderboardUiHarness> _signedInAccount(
  WidgetTester tester, {
  LeaderboardMe? me,
}) async {
  final harness = await createUiHarness();
  signInNative(harness, me: me);
  await harness.state.account.refresh();
  await harness.pump(
    tester,
    Scaffold(body: LeaderboardAccountTab(key: UniqueKey())),
  );
  return harness;
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('signed-out account tab shows registration and recovery', (
    tester,
  ) async {
    final harness = await createUiHarness();
    await harness.pump(tester, const Scaffold(body: LeaderboardAccountTab()));
    expect(find.text(en.leaderboardRegisterTitle), findsOneWidget);
    expect(find.text(en.leaderboardRecoverTitle), findsOneWidget);
  });

  testWidgets('shows profile details and updates privacy with recovery code', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    harness.api.updatePrivacyHandler = (hideCallsign, recoveryCode) async {
      expect(hideCallsign, isTrue);
      expect(recoveryCode, 'CODE');
      return const LeaderboardPrivacyResult(hideCallsign: true);
    };
    await harness.pump(tester, const Scaffold(body: LeaderboardAccountTab()));
    expect(find.text(en.leaderboardAccountTitle), findsOneWidget);
    expect(
      find.text(
        en.leaderboardRecoveryPublicId('pb_0123456789abcdef0123456789abcdef'),
      ),
      findsOneWidget,
    );
    expect(
      find.text(en.leaderboardAccountStation('BI1QJQ', 'AS')),
      findsOneWidget,
    );
    expect(find.text(en.leaderboardUnverifiedBadge), findsOneWidget);
    expect(
      find.text(en.leaderboardConsentAccepted(kConsentVersion)),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('leaderboardHideCallsignSwitch')),
          )
          .value,
      isFalse,
    );

    await tester.tap(find.byKey(const Key('leaderboardHideCallsignSwitch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('updatePrivacy')));

    await tester.tap(find.byKey(const Key('leaderboardHideCallsignSwitch')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('updatePrivacy'));
    expect(harness.state.accountState.me?.hideCallsign, isTrue);
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('leaderboardHideCallsignSwitch')),
          )
          .value,
      isTrue,
    );
  });

  testWidgets(
    'shows verified badge and fallbacks for optional profile fields',
    (tester) async {
      final me = LeaderboardMe.fromJson(<String, Object?>{
        ...meJson(hideCallsign: true),
        'stationCallsign': null,
        'stationContinent': null,
        'callsignVerified': true,
        'consentVersion': null,
        'consentedAt': null,
      });
      await _signedInAccount(tester, me: me);
      expect(find.text(en.leaderboardVerifiedBadge), findsOneWidget);
      expect(
        find.text(en.leaderboardAccountStation('Anonymous', '-')),
        findsOneWidget,
      );
      expect(
        find.text(en.leaderboardConsentAccepted(kConsentVersion)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('leaderboardHideCallsignSwitch')),
            )
            .value,
        isTrue,
      );
    },
  );

  testWidgets('rotates token and surfaces failures', (tester) async {
    final harness = await _signedInAccount(tester);
    harness.api.rotateTokenHandler = () async => const LeaderboardTokenRefresh(
      tokenExpiresAt: 1767225600000 + 8888000,
      token: 'new-token',
    );
    await tester.tap(find.byKey(const Key('leaderboardRotateTokenButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('rotateToken'));
    expect(harness.store.credentials?.token, 'new-token');

    harness.api.rotateTokenHandler = () async =>
        throw const LeaderboardApiFailure(
          statusCode: 429,
          code: LeaderboardErrorCodes.rateLimited,
          details: LeaderboardApiFailureDetails(retryAfterSeconds: 3),
        );
    await tester.tap(find.byKey(const Key('leaderboardRotateTokenButton')));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardFailureRateLimited(3)), findsOneWidget);
  });

  testWidgets('rotates the recovery code and shows new recovery info', (
    tester,
  ) async {
    final harness = await _signedInAccount(tester);
    harness.api.rotateRecoveryCodeHandler = (code) async {
      expect(code, 'CODE');
      return const LeaderboardRecoveryRotation(
        recoveryCode: 'NEW-RECOVERY',
        tokenExpiresAt: 1767225600000 + 9999000,
        token: 'rotated-token',
      );
    };
    await tester.tap(find.byKey(const Key('leaderboardRotateRecoveryButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('rotateRecoveryCode')));

    await tester.tap(find.byKey(const Key('leaderboardRotateRecoveryButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('rotateRecoveryCode'));
    expect(harness.store.credentials?.token, 'rotated-token');
    expect(
      harness.state.accountState.recoveryInfo?.recoveryCode,
      'NEW-RECOVERY',
    );
  });

  testWidgets('changes callsign through the two-field dialog', (tester) async {
    final harness = await _signedInAccount(tester);
    String? changedCallsign;
    harness.api.changeCallsignHandler = (callsign, code) async {
      changedCallsign = callsign;
      expect(code, 'CODE');
      return testMe();
    };
    await tester.tap(find.byKey(const Key('leaderboardChangeCallsignButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.leaderboardCancel));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('changeCallsign')));

    await tester.tap(find.byKey(const Key('leaderboardChangeCallsignButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardFormFirst')),
      'BA4YYY',
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardFormSecond')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardFormConfirmButton')));
    await tester.pumpAndSettle();
    expect(changedCallsign, 'BA4YYY');
    expect(harness.state.accountState.me?.stationCallsign, 'BI1QJQ');
  });

  testWidgets('submits a callsign claim and reports confirmation', (
    tester,
  ) async {
    final harness = await _signedInAccount(tester);
    String? evidence;
    harness.api.submitClaimHandler = (callsign, ref) async {
      expect(callsign, 'BA4YYY');
      evidence = ref;
      return const LeaderboardClaimResult(claimId: 'clm_1', status: 'pending');
    };
    await tester.tap(find.byKey(const Key('leaderboardSubmitClaimButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.leaderboardCancel));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('submitClaim')));

    await tester.tap(find.byKey(const Key('leaderboardSubmitClaimButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardFormFirst')),
      'BA4YYY',
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardFormSecond')),
      'license-1',
    );
    await tester.tap(find.byKey(const Key('leaderboardFormConfirmButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(evidence, 'license-1');
    expect(find.text(en.leaderboardClaimSubmitted), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('requests deletion and cancels it from the pending view', (
    tester,
  ) async {
    final harness = await _signedInAccount(tester);
    harness.api.deleteMeHandler = (code) async {
      expect(code, 'CODE');
      return const LeaderboardDeletionResult(
        status: 'pending_deletion',
        purgeAfter: 1767825600000,
      );
    };
    await tester.tap(find.byKey(const Key('leaderboardDeleteButton')));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardDeleteDialogTitle), findsOneWidget);
    expect(find.text(en.leaderboardDeleteDialogBody), findsOneWidget);
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('deleteMe')));

    await tester.tap(find.byKey(const Key('leaderboardDeleteButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('deleteMe'));
    expect(find.text(en.leaderboardPendingDeletion), findsOneWidget);

    harness.api.cancelDeletionHandler = (code, _) async {
      expect(code, 'CODE');
      return const LeaderboardCancelDeletionResult(status: 'active');
    };
    await tester.tap(
      find.byKey(const Key('leaderboardAccountCancelDeletionButton')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, isNot(contains('cancelDeletion')));

    await tester.tap(
      find.byKey(const Key('leaderboardAccountCancelDeletionButton')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('cancelDeletion'));
    expect(harness.state.accountState.pendingDeletion, isFalse);
    expect(find.text(en.leaderboardAccountTitle), findsOneWidget);
  });

  testWidgets('pending deletion view shows cancel failures', (tester) async {
    final harness = await _signedInAccount(tester);
    harness.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
      status: 'pending_deletion',
      purgeAfter: 1767825600000,
    );
    harness.api.cancelDeletionHandler = (_, _) async =>
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
    await harness.state.account.deleteMe('CODE');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('leaderboardAccountCancelDeletionButton')),
    );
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

  testWidgets('signs out with revoke and returns to signed-out view', (
    tester,
  ) async {
    final harness = await _signedInAccount(tester);
    harness.api.revokeTokenHandler = () async =>
        const LeaderboardRevokeResult(revoked: true);
    await tester.tap(find.byKey(const Key('leaderboardSignOutButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.calls, contains('revokeToken'));
    expect(harness.store.credentials, isNull);
    expect(harness.state.accountState.isSignedIn, isFalse);
    expect(find.text(en.leaderboardSignedOut), findsOneWidget);
    expect(find.text(en.leaderboardRegisterTitle), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
    testWidgets('account view fits a narrow phone (${locale.languageCode})', (
      tester,
    ) async {
      final harness = await createUiHarness();
      signInNative(harness);
      await harness.state.account.refresh();
      await harness.pump(
        tester,
        const Scaffold(body: LeaderboardAccountTab()),
        locale: locale,
        textScale: 1.3,
        size: const Size(372, 700),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('leaderboardSignOutButton')), findsOneWidget);
    });
  }
}
