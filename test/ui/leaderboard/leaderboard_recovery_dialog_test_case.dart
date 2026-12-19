import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_recovery_dialog.dart';

import 'leaderboard_ui_test_support.dart';

void main() {
  testWidgets('shows child when no recovery info is pending', (tester) async {
    final harness = await createUiHarness();
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRecoveryDialog(child: Text('page-body'))),
    );
    expect(find.text('page-body'), findsOneWidget);
    expect(find.text('Save these recovery details'), findsNothing);
  });

  testWidgets(
    'blocks the page with one-time recovery material until confirmed',
    (tester) async {
      final harness = await createUiHarness();
      configureRegistration(harness.api, token: 'token-1');
      configureHappyMe(harness.api);
      final registered = await harness.state.account.register(
        callsign: 'BI1QJQ',
      );
      expect(registered, isTrue);
      await harness.pump(
        tester,
        const Scaffold(
          body: LeaderboardRecoveryDialog(child: Text('page-body')),
        ),
      );
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l10n.leaderboardRecoveryDialogTitle), findsOneWidget);
      expect(find.text(l10n.leaderboardRecoveryDialogBody), findsOneWidget);
      expect(
        find.text(
          l10n.leaderboardRecoveryPlayerId(
            'pl_0123456789abcdef0123456789abcdef',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          l10n.leaderboardRecoveryPublicId(
            'pb_0123456789abcdef0123456789abcdef',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(l10n.leaderboardRecoveryCodeValue('RECOVERY-1')),
        findsOneWidget,
      );
      expect(
        harness.state.accountState.recoveryInfo?.recoveryCode,
        'RECOVERY-1',
      );

      await tester.tap(
        find.byKey(const Key('leaderboardRecoveryDialogConfirm')),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.leaderboardRecoveryDialogTitle), findsNothing);
      expect(find.text('page-body'), findsOneWidget);
      expect(harness.state.accountState.hasRecoveryInfo, isFalse);
    },
  );
}
