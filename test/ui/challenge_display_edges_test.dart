import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/training_review_vs_card.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  group('ChallengeDisplayInfo', () {
    test('an armed challenge keeps its snapshot', () {
      final info = ChallengeDisplayInfo.fromPending(_pendingChallenge());

      expect(info.isActive, isFalse);
      expect(info.pending, isNotNull);
      expect(info.contestId, 'CQ-WPX');
      expect(info.durationMinutes, 12);
    });

    test('a stored Chinese challenge is recognized in the UI', () {
      final pending = PendingChallenge.fromJson(
        _pendingChallenge(accentId: 'cn').toJson(),
      );
      final info = ChallengeDisplayInfo.fromPending(pending);

      expect(pending.hasKnownAccent, isTrue);
      expect(info.hasKnownAccent, isTrue);
      expect(info.accentId, 'cn');
    });

    test('an active run without a challenge target is rejected', () {
      final run = TrainingRunMetadata(
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'run',
          difficultyId: 'standard',
        ),
        environment: const TrainingRunEnvironment(
          seeds: TrainingSeeds(questionSeed: 778899, audioSeed: 112233),
        ),
        start: TrainingRunStart(
          runId: 'no-target',
          startedAt: DateTime.utc(2026, 12, 13),
        ),
      );

      expect(
        () => ChallengeDisplayInfo.fromActiveRun(run),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('unknown contest, accent and difficulty fall back to their ids', () {
      final info = ChallengeDisplayInfo.fromPending(
        _pendingChallenge(
          session: const TrainingSession(
            contestId: 'NOT-A-CONTEST',
            contestName: 'Not a contest',
            modeId: 'run',
            difficultyId: 'impossible',
          ),
          accentId: 'mars',
        ),
      );

      expect(info.contestId, 'NOT-A-CONTEST');
      expect(challengeContestLabel(info), 'NOT-A-CONTEST');
      expect(info.hasKnownContest, isFalse);
      expect(info.hasKnownMode, isTrue);
      expect(info.accentId, 'mars');
      expect(info.hasKnownAccent, isFalse);
      expect(challengeDifficultyLabel(l10n, info), 'impossible');
    });

    test('known values are rendered with their localized labels', () {
      final info = ChallengeDisplayInfo.fromPending(_pendingChallenge());

      expect(info.hasKnownContest, isTrue);
      expect(info.hasKnownAccent, isTrue);
      expect(challengeContestLabel(info), isNot('CQ-WPX'));
      expect(challengeDifficultyLabel(l10n, info), isNot('standard'));
      expect(challengeModeLabel(l10n, info), isNot('run'));
    });
  });

  group('armed banners', () {
    test('the contest page stacks the replay above the armed challenge', () {
      final replay = _pendingReplay();
      final pending = _pendingChallenge();

      final banners = contestArmedBanners(
        pendingReplay: replay,
        pendingChallenge: pending,
        activeChallenge: null,
      );

      expect(banners.whereType<ReplayArmedBanner>(), hasLength(1));
      expect(banners.whereType<ChallengeArmedBanner>(), hasLength(1));
      expect(
        banners.whereType<ChallengeArmedBanner>().single.showLockHint,
        isTrue,
      );
    });

    test(
      'a live challenge replaces the armed snapshot in the training page',
      () {
        final replay = _pendingReplay();
        final pending = _pendingChallenge();
        final active = ChallengeDisplayInfo.fromActiveRun(_activeRun());

        final withChallenge = trainingArmedBanners(
          pendingReplay: replay,
          pendingChallenge: pending,
          activeChallenge: active,
        );
        expect(withChallenge.whereType<ReplayArmedBanner>(), isEmpty);
        expect(withChallenge.whereType<ChallengeArmedBanner>(), hasLength(1));

        final standby = trainingArmedBanners(
          pendingReplay: replay,
          pendingChallenge: pending,
          activeChallenge: null,
        );
        expect(standby.whereType<ReplayArmedBanner>(), hasLength(1));
        expect(standby.whereType<ChallengeArmedBanner>(), hasLength(1));
        expect(
          standby.whereType<ChallengeArmedBanner>().single.showLockHint,
          isTrue,
        );
      },
    );
  });

  testWidgets('a field anchor without a registry renders its child as is', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SettingsFieldAnchor(
          focusKey: 'trainingDuration',
          child: Text('duration field'),
        ),
      ),
    );

    expect(find.text('duration field'), findsOneWidget);
    expect(find.byType(KeyedSubtree), findsNothing);
  });

  group('TrainingReviewVsCard', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      required int score,
      required int targetScore,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TrainingReviewVsCard(
              review: _review(score),
              target: ChallengeTarget(
                result: TrainingRunScore(
                  score: targetScore,
                  qsoCount: 20,
                  correctCount: 19,
                ),
                effectiveDurationSeconds: 600,
                challengerCallsign: 'BA4YYY',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a lower score shows the behind copy', (tester) async {
      await pumpCard(tester, score: 12000, targetScore: 12250);

      expect(find.text('Behind by 250 pts'), findsOneWidget);
      expect(find.byKey(const Key('reviewVsCard')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the same score shows the tie copy', (tester) async {
      await pumpCard(tester, score: 12250, targetScore: 12250);

      expect(find.text('Tie'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

PendingChallenge _pendingChallenge({
  TrainingSession session = const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  String accentId = 'us',
}) => PendingChallenge(
  session: session,
  setup: TrainingSetup(
    seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
    accentId: accentId,
    durationMinutes: 12,
  ),
  target: const ChallengeTarget(
    result: TrainingRunScore(score: 9100, qsoCount: 18, correctCount: 17),
    effectiveDurationSeconds: 720,
    challengerCallsign: 'BA4YYY',
  ),
  armedAtUtc: DateTime.utc(2026, 12, 12),
);

PendingReplay _pendingReplay() => PendingReplay(
  runId: 'recorded-run',
  session: const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
  armedAtUtc: DateTime.utc(2026, 12, 12),
);

TrainingRunMetadata _activeRun() => TrainingRunMetadata(
  session: const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  environment: const TrainingRunEnvironment(
    seeds: TrainingSeeds(questionSeed: 42, audioSeed: 43),
    configuredDurationMinutes: 12,
  ),
  start: TrainingRunStart(
    runId: 'live-run',
    startedAt: DateTime.utc(2026, 12, 13),
  ),
  challengeTarget: const ChallengeTarget(
    result: TrainingRunScore(score: 9100, qsoCount: 18, correctCount: 17),
    effectiveDurationSeconds: 720,
    challengerCallsign: 'BA4YYY',
  ),
);

TrainingRunReview _review(int score) => TrainingRunReview(
  metadata: _activeRun(),
  tally: TrainingRunTally(
    score: TrainingRunScore(score: score, qsoCount: 18, correctCount: 17),
    errors: const TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(
    endedAt: DateTime.utc(2026, 12, 13, 1),
    endReason: 'duration_elapsed',
  ),
);
