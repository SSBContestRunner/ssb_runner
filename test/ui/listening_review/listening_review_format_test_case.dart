import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/qso_replay_plan.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_format.dart';
import 'package:ssb_runner/ui/listening_review/review_playback_actions.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  group('formatPracticeRunTime', () {
    testWidgets('an unknown start falls back to the unknown label', (
      tester,
    ) async {
      String? text;

      await pumpScopedApp(
        tester,
        Builder(
          builder: (context) {
            text = formatPracticeRunTime(
              context,
              const PracticeRunSchedule(),
              l10n,
            );
            return const SizedBox.shrink();
          },
        ),
      );

      expect(text, l10n.historyUnknownTime);
    });

    testWidgets('a known start renders the local date and 24h time', (
      tester,
    ) async {
      final started = DateTime.utc(2026, 11, 10, 9, 5);
      late MaterialLocalizations loc;
      String? text;

      await pumpScopedApp(
        tester,
        Builder(
          builder: (context) {
            loc = MaterialLocalizations.of(context);
            text = formatPracticeRunTime(
              context,
              PracticeRunSchedule(startedAtUtc: started),
              l10n,
            );
            return const SizedBox.shrink();
          },
        ),
      );

      final local = started.toLocal();
      expect(
        text,
        '${loc.formatCompactDate(local)} '
        '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}',
      );
    });

    testWidgets('an estimated start is marked as approximate', (tester) async {
      final started = DateTime.utc(2026, 11, 10, 9, 5);
      late MaterialLocalizations loc;
      String? text;

      await pumpScopedApp(
        tester,
        Builder(
          builder: (context) {
            loc = MaterialLocalizations.of(context);
            text = formatPracticeRunTime(
              context,
              PracticeRunSchedule(
                startedAtUtc: started,
                startedAtEstimated: true,
              ),
              l10n,
            );
            return const SizedBox.shrink();
          },
        ),
      );

      final local = started.toLocal();
      final plain =
          '${loc.formatCompactDate(local)} '
          '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}';
      expect(text, l10n.historyApproxTime(plain));
    });
  });

  group('practice run labels', () {
    test('an unknown contest id keeps the stored display name', () {
      expect(
        practiceRunContestName(l10n, const PracticeRunContest()),
        l10n.historyUnknownContest,
      );
      expect(
        practiceRunContestName(
          l10n,
          const PracticeRunContest(
            contestId: 'GONE',
            contestName: 'Retired contest',
          ),
        ),
        'Retired contest',
      );
    });

    test('a known contest id resolves to the registry name', () {
      expect(
        practiceRunContestName(
          l10n,
          const PracticeRunContest(contestId: 'CQ-WPX', contestName: 'old'),
        ),
        isNot('old'),
      );
    });

    test('mode labels fall back for unknown and empty ids', () {
      expect(practiceRunModeName(l10n, null), l10n.historyUnknownValue);
      expect(practiceRunModeName(l10n, ''), l10n.historyUnknownValue);
      expect(practiceRunModeName(l10n, 'nope'), l10n.historyUnknownValue);
      for (final id in ['run', 'search-and-pounce', 'pileup']) {
        expect(practiceRunModeName(l10n, id), l10n.trainingModeLabelById(id));
      }
    });

    test('difficulty labels fall back for unknown and empty ids', () {
      expect(practiceRunDifficultyName(l10n, null), l10n.historyUnknownValue);
      expect(practiceRunDifficultyName(l10n, ''), l10n.historyUnknownValue);
      expect(practiceRunDifficultyName(l10n, 'nope'), l10n.historyUnknownValue);
      for (final id in ['beginner', 'standard', 'advanced']) {
        expect(
          practiceRunDifficultyName(l10n, id),
          l10n.trainingDifficultyLabelById(id),
        );
      }
    });
  });

  group('replay labels', () {
    test('every unavailable reason has a label', () {
      expect(
        replayReasonLabel(l10n, ReplayUnavailableReason.missingMetadata),
        l10n.replayReasonMissingMetadata,
      );
      expect(
        replayReasonLabel(l10n, ReplayUnavailableReason.missingPhonicDirs),
        l10n.replayReasonMissingPhonicDirs,
      );
      expect(
        replayReasonLabel(l10n, ReplayUnavailableReason.phonicMismatch),
        l10n.replayReasonPhonicMismatch,
      );
      expect(
        replayReasonLabel(l10n, ReplayUnavailableReason.missingExchangeText),
        l10n.replayReasonMissingExchangeText,
      );
      expect(
        replayReasonLabel(l10n, ReplayUnavailableReason.unknownContest),
        l10n.replayReasonUnknownContest,
      );
      expect(replayReasonLabel(l10n, null), l10n.replayNoAudioAvailable);
    });

    test('every failure has a label and none stays empty', () {
      expect(
        replayFailureLabel(l10n, QsoVoiceReplayFailure.audioUnavailable),
        l10n.replayFailedAudioUnavailable,
      );
      expect(
        replayFailureLabel(l10n, QsoVoiceReplayFailure.missingVoice),
        l10n.replayFailedMissingVoice,
      );
      expect(
        replayFailureLabel(l10n, QsoVoiceReplayFailure.composeFailed),
        l10n.replayFailedCompose,
      );
      expect(
        replayFailureLabel(l10n, QsoVoiceReplayFailure.emptyAudio),
        l10n.replayFailedEmpty,
      );
      expect(
        replayFailureLabel(l10n, QsoVoiceReplayFailure.rowMissing),
        l10n.replayFailedRowMissing,
      );
      expect(replayFailureLabel(l10n, null), '');
    });
  });

  group('showReplayFailureIfAny', () {
    testWidgets('no failure shows nothing', (tester) async {
      late VoidCallback trigger;

      await pumpScopedApp(
        tester,
        Builder(
          builder: (context) {
            trigger = () => showReplayFailureIfAny(context, l10n, null);
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pump();
      trigger();
      await pumpToastFrames(tester);

      expect(find.byType(Text), findsNothing);
    });

    testWidgets('a failure raises one warning toast', (tester) async {
      late VoidCallback trigger;

      await pumpScopedApp(
        tester,
        Builder(
          builder: (context) {
            trigger = () => showReplayFailureIfAny(
              context,
              l10n,
              QsoVoiceReplayFailure.composeFailed,
            );
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pump();
      trigger();
      await pumpToastFrames(tester);

      expect(find.text(l10n.replayFailedCompose), findsOneWidget);

      await settleToasts(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('playReviewRecord', () {
    testWidgets('an active session refuses to play', (tester) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);
      harness.manager.pushPhase(ContestSessionPhase.running);
      late VoidCallback trigger;

      await pumpScopedApp(
        tester,
        Consumer(
          builder: (context, ref, _) {
            trigger = () => playReviewRecord(context, ref, (
              runId: 'run-1',
              row: reviewRow(),
              content: ReplayContent.both,
              contestId: null,
              blind: false,
              forceRestart: false,
            ));
            return const SizedBox.shrink();
          },
        ),
        overrides: harness.overrides,
      );

      trigger();
      await pumpToastFrames(tester);

      expect(find.text(l10n.listeningReviewUnavailable), findsOneWidget);
      expect(harness.replay.requests, isEmpty);

      await settleToasts(tester);
    });

    testWidgets('an idle session plays the requested record', (tester) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);
      late VoidCallback trigger;

      await pumpScopedApp(
        tester,
        Consumer(
          builder: (context, ref, _) {
            trigger = () => playReviewRecord(context, ref, (
              runId: 'run-1',
              row: reviewRow(),
              content: ReplayContent.callOnly,
              contestId: null,
              blind: false,
              forceRestart: true,
            ));
            return const SizedBox.shrink();
          },
        ),
        overrides: harness.overrides,
      );

      trigger();
      await tester.pump();
      await tester.pump();

      expect(harness.replay.requests, hasLength(1));
      expect(harness.replay.requests.single.call.text, 'K1ABC');
      expect(tester.takeException(), isNull);
    });
  });

  group('effectiveMarked', () {
    testWidgets('the overlay wins over the persisted flag', (tester) async {
      final harness = await ReviewHarness.create(fakeMarkStore: true);
      addTearDown(harness.dispose);
      final row = reviewRow();
      final results = <bool>[];

      await pumpScopedApp(
        tester,
        Consumer(
          builder: (context, ref, _) {
            results.add(effectiveMarked(ref, row));
            return const SizedBox.shrink();
          },
        ),
        overrides: harness.overrides,
      );

      expect(results.single, isFalse);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
        listen: false,
      );
      container
          .read(qsoMarkOverlayProvider.notifier)
          .toggle(
            key: QsoMarkKey(runId: row.runId, qsoId: row.id),
            confirmed: false,
          );
      await tester.pump();

      expect(results.last, isTrue);
    });

    testWidgets('a persisted mark shows without an overlay entry', (
      tester,
    ) async {
      final harness = await ReviewHarness.create();
      addTearDown(harness.dispose);
      final row = reviewRow(isMarked: true);
      final results = <bool>[];

      await pumpScopedApp(
        tester,
        Consumer(
          builder: (context, ref, _) {
            results.add(effectiveMarked(ref, row));
            return const SizedBox.shrink();
          },
        ),
        overrides: harness.overrides,
      );

      expect(results.single, isTrue);
    });
  });
}
