import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/replay_status_capsule.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

void main() {
  testWidgets('a second tap on the capsule closes its popover', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) {
          AppL10n.current = AppLocalizations.of(context);
          return child ?? const SizedBox.shrink();
        },
        home: Scaffold(
          body: Center(
            child: ReplayStatusCapsule(
              pending: _pendingReplay(),
              duration: 600,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('replayStatusCapsule')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replayDetailPanel')), findsOneWidget);

    // The capsule stays the tap target while the panel is open, so tapping it
    // again closes the popover instead of opening a second one.
    await tester.tap(find.byKey(const Key('replayStatusCapsule')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('replayDetailPanel')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

PendingReplay _pendingReplay() => PendingReplay(
  runId: 'recorded-run',
  session: const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  seeds: const TrainingSeeds(questionSeed: 4242, audioSeed: 4343),
  armedAtUtc: DateTime.utc(2026, 12, 12, 8, 30),
);
