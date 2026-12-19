import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/live_question_mark_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_failure_toaster.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../qso_voice_replay_fakes.dart';
import 'listening_review_ui_harness.dart';

/// A manager whose draft star may always be toggled.
class _DraftMarkManager extends ReplayTestManager {
  new({required super.contestDataManager});

  @override
  bool get canToggleQuestionMark => true;

  @override
  void toggleQuestionMark() => questionMarks.toggle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  group('LiveQuestionMarkButton', () {
    testWidgets('a disabled star ignores taps', (tester) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);

      await pumpScopedApp(
        tester,
        Scaffold(body: LiveQuestionMarkButton(key: UniqueKey())),
        overrides: [
          ...harness.overrides,
          canEditQuestionMarkProvider.overrideWithValue(false),
        ],
      );

      expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.star_border_rounded));
      await tester.pump();

      expect(harness.manager.questionMarks.marked, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an enabled star toggles the draft mark', (tester) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);
      final manager = _DraftMarkManager(
        contestDataManager: buildTestDataManager(harness.settings),
      );
      addTearDown(manager.dispose);

      await pumpScopedApp(
        tester,
        Scaffold(body: LiveQuestionMarkButton(key: UniqueKey())),
        overrides: [
          appDatabaseProvider.overrideWithValue(harness.database),
          appSettingsProvider.overrideWithValue(harness.settings),
          contestManagerProvider.overrideWithValue(manager),
          qsoVoiceReplayServiceProvider.overrideWithValue(harness.replay),
          canEditQuestionMarkProvider.overrideWithValue(true),
        ],
      );

      await tester.tap(find.byIcon(Icons.star_border_rounded));
      await tester.pump();
      await tester.pump();

      expect(manager.questionMarks.marked, isTrue);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('QsoMarkFailureToaster', () {
    testWidgets('a rolled-back write raises one toast', (tester) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);
      final failures = StreamController<QsoMarkFailure>.broadcast();
      addTearDown(failures.close);

      await pumpScopedApp(
        tester,
        Scaffold(body: QsoMarkFailureToaster(key: UniqueKey())),
        overrides: [
          ...harness.overrides,
          qsoMarkFailuresProvider.overrideWith((ref) => failures.stream),
        ],
      );
      await tester.pump();

      failures.add(
        const QsoMarkFailure(seq: 1, key: QsoMarkKey(runId: 'run-1', qsoId: 1)),
      );
      await pumpToastFrames(tester);

      expect(find.text(l10n.markSaveFailed), findsOneWidget);

      // The same sequence number must not raise a second toast.
      failures.add(
        const QsoMarkFailure(seq: 1, key: QsoMarkKey(runId: 'run-1', qsoId: 2)),
      );
      await pumpToastFrames(tester);

      expect(find.text(l10n.markSaveFailed), findsOneWidget);

      await settleToasts(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a stream failure without a value stays silent', (
      tester,
    ) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);

      await pumpScopedApp(
        tester,
        Scaffold(body: QsoMarkFailureToaster(key: UniqueKey())),
        overrides: [
          ...harness.overrides,
          qsoMarkFailuresProvider.overrideWith(
            (ref) => Stream<QsoMarkFailure>.error(StateError('boom')),
          ),
        ],
      );
      await tester.pump();
      await pumpToastFrames(tester);

      expect(find.text(l10n.markSaveFailed), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
