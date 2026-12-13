import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/share/share_result.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/main_page/challenge_accept_dialog.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/training_review_overlay.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';
import 'package:ssb_runner/ui/share/share_session_dialog.dart';
import 'package:ssb_runner/ui/share/share_text_report.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import 'ui/qso_voice_replay_fakes.dart';
import 'ui/test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('SharePosterPainter', () {
    test('renders deterministic 1080x1440 PNGs in light and dark themes across all locales', () async {
      await loadBundledTestFonts();
      final locales = <String, Locale>{
        'zh-Hans': const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
        ),
        'zh-Hant': const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
        ),
        'en': const Locale('en'),
        'ja': const Locale('ja'),
      };

      for (final entry in locales.entries) {
        final payload = SharePayload.fromReview(
          _sampleReview(withTarget: true),
          languageId: entry.key,
          themeId: 'l',
          includeCallsign: true,
          includeChallengeTarget: true,
          stationCallsign: 'BG1XXX',
        );
        final l10n = lookupAppLocalizations(entry.value);
        final fontScript = appFontScriptForLocale(entry.value);

        for (final theme in SharePosterTheme.values) {
          final painter = SharePosterPainter(
            payload: payload,
            strings: SharePosterStrings.from(l10n),
            theme: theme,
            showChallenge: true,
            fontScript: fontScript,
            modeLabels: shareModeLabels(l10n),
            difficultyLabels: shareDifficultyLabels(l10n),
            accentLabels: shareAccentLabels(l10n),
          );
          final bytes = await painter.renderPng();
          // PNG magic signature + IHDR width (1080) & height (1440).
          expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
          final header = ByteData.sublistView(bytes, 16, 24);
          expect(header.getUint32(0), 1080);
          expect(header.getUint32(4), 1440);
        }
      }
    });

    test('buildShareTextReport matches golden expectedReports across all 4 locales', () {
      final fixture = jsonDecode(
        File('test/fixtures/share_payload_vectors.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final vectors = fixture['vectors'] as List<dynamic>;
      expect(vectors.length, greaterThanOrEqualTo(3));

      final locales = <String, Locale>{
        'zh-Hans': const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
        ),
        'zh-Hant': const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
        ),
        'en': const Locale('en'),
        'ja': const Locale('ja'),
      };

      for (final raw in vectors) {
        final vec = raw as Map<String, dynamic>;
        final payload = SharePayload.decodeToken(vec['token'] as String);
        final expectedReports = vec['expectedReports'] as Map<String, dynamic>;
        for (final entry in locales.entries) {
          final l10n = lookupAppLocalizations(entry.value);
          final actual = buildShareTextReport(
            payload,
            l10n,
            baseUrl: 'https://s.ssbrunner.com',
          );
          expect(
            actual,
            expectedReports[entry.key],
            reason: 'vector ${vec['name']} locale ${entry.key}',
          );
        }
      }
    });

    test(
      'text report includes PK summary only when challenge target is present',
      () {
        final l10n = lookupAppLocalizations(const Locale('en'));
        final withVs = SharePayload.fromReview(
          _sampleReview(withTarget: true),
          languageId: 'en',
          themeId: 'l',
          includeCallsign: true,
          includeChallengeTarget: true,
          stationCallsign: 'BG1XXX',
        );
        final withoutVs = SharePayload.fromReview(
          _sampleReview(withTarget: true),
          languageId: 'en',
          themeId: 'l',
          includeCallsign: false,
          includeChallengeTarget: false,
          stationCallsign: 'BG1XXX',
        );

        final reportVs = buildShareTextReport(withVs, l10n);
        expect(reportVs, contains('[PK]'));
        expect(reportVs, contains('BA4YYY'));
        expect(reportVs, contains('BG1XXX'));

        final reportNoVs = buildShareTextReport(withoutVs, l10n);
        expect(reportNoVs, isNot(contains('[PK]')));
        expect(reportNoVs, isNot(contains('BG1XXX')));
      },
    );
  });

  group('ShareSessionDialog', () {
    testWidgets('triggers all 5 sharing actions and privacy/VS switches', (
      tester,
    ) async {
      await _ensureFonts(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Uint8List? copiedPng;
      String? savedName;
      final copiedTexts = <String>[];

      await tester.pumpWidget(
        ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ShareSessionDialog(
                review: _sampleReview(withTarget: true),
                stationCallsign: 'BG1XXX',
                shareBaseUrl: 'https://s.ssbrunner.com',
                onCopyPng: (bytes) async {
                  copiedPng = bytes;
                  return ShareCopyStatus.copied;
                },
                onSavePng: ({required suggestedName, required bytes}) async {
                  savedName = suggestedName;
                  return ShareSaveResult(displayName: suggestedName);
                },
                onCopyText: (text) async => copiedTexts.add(text),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('shareWeChatQrCode')), findsOneWidget);
      expect(find.byKey(const Key('shareShowChallengeSwitch')), findsOneWidget);

      await tester.tap(find.byKey(const Key('shareCopyImageButton')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      expect(copiedPng, isNotNull);
      expect(copiedPng!.length, greaterThan(1000));

      await tester.tap(find.byKey(const Key('shareSavePngButton')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      expect(savedName, 'ssb-runner-cq-ww-ssb-123456.png');

      await tester.ensureVisible(find.byKey(const Key('shareCopyTextButton')));
      await tester.tap(find.byKey(const Key('shareCopyTextButton')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('shareCopyLinkButton')));
      await tester.tap(find.byKey(const Key('shareCopyLinkButton')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('shareCopyTokenButton')));
      await tester.tap(find.byKey(const Key('shareCopyTokenButton')));
      await tester.pump();
      expect(copiedTexts, hasLength(3));
      expect(copiedTexts[0], contains('BG1XXX'));
      expect(copiedTexts[0], contains('[PK]'));
      expect(copiedTexts[1], startsWith('https://s.ssbrunner.com/#v1='));
      expect(copiedTexts[2], startsWith('SSB-CHALLENGE-v1:'));

      // Toggle Hide Callsign & Hide VS Strip -> payload drops both.
      await tester.ensureVisible(
        find.byKey(const Key('shareHideCallsignSwitch')),
      );
      await tester.tap(find.byKey(const Key('shareHideCallsignSwitch')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const Key('shareShowChallengeSwitch')),
      );
      await tester.tap(find.byKey(const Key('shareShowChallengeSwitch')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('shareCopyTextButton')));
      await tester.tap(find.byKey(const Key('shareCopyTextButton')));
      await tester.pump();
      expect(copiedTexts.last, isNot(contains('BG1XXX')));
      expect(copiedTexts.last, isNot(contains('[PK]')));

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('TrainingReviewOverlay VS & Share', () {
    testWidgets('shows VS card and disables Share when qsoCount == 0', (
      tester,
    ) async {
      await _ensureFonts(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);
      late _ReviewNotifier notifier;

      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            appSettingsProvider.overrideWithValue(settings),
            sessionReviewProvider.overrideWith(() {
              return notifier = _ReviewNotifier();
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: TrainingReviewOverlay()),
          ),
        ),
      );

      notifier.push(_sampleReview(withTarget: true));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('reviewVsCard')), findsOneWidget);
      expect(find.text('Ahead by 320 pts'), findsOneWidget);
      final shareBtn = tester.widget<TextButton>(
        find.byKey(const Key('reviewShareButton')),
      );
      expect(shareBtn.onPressed, isNotNull);

      notifier.push(_sampleReview(withTarget: false, qsoCount: 0, score: 0));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('reviewVsCard')), findsNothing);
      final zeroBtn = tester.widget<TextButton>(
        find.byKey(const Key('reviewShareButton')),
      );
      expect(zeroBtn.onPressed, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('ChallengeAcceptDialog & ChallengeArmedBanner', () {
    testWidgets('parses battle report, arms challenge, and cancels with undo', (
      tester,
    ) async {
      await _ensureFonts(tester);
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);
      final manager = _ChallengeTestManager(
        contestDataManager: buildTestDataManager(settings),
      );
      addTearDown(manager.dispose);

      final payload = SharePayload.fromReview(
        _sampleReview(withTarget: false),
        languageId: 'en',
        themeId: 'l',
        includeCallsign: true,
        includeChallengeTarget: false,
        stationCallsign: 'BA4YYY',
      );
      final battleReport =
          'Result summary\nCome challenge: ${payload.shareUrl()}';

      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            appSettingsProvider.overrideWithValue(settings),
            contestManagerProvider.overrideWithValue(manager),
          ],
          child: ToastificationWrapper(
            child: MaterialApp(
              theme: AppTheme.light,
              locale: const Locale('en'),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Column(
                    children: [
                      ElevatedButton(
                        onPressed: () => showChallengeAcceptDialog(ctx),
                        child: const Text('Open'),
                      ),
                      ValueListenableBuilder<int>(
                        valueListenable: settings.settingsRevision,
                        builder: (context, _, _) {
                          final pending = settings.pendingChallenge;
                          if (pending == null) return const SizedBox.shrink();
                          return ChallengeArmedBanner(pending: pending);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('challengeInput')),
        battleReport,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('challengeArmButton')));
      await tester.pumpAndSettle();

      expect(settings.pendingChallenge, isNotNull);
      expect(settings.pendingChallenge!.target.challengerCallsign, 'BA4YYY');
      expect(find.byKey(const Key('challengeArmedBanner')), findsOneWidget);

      // Cancel and undo.
      await tester.tap(find.text('Cancel challenge'));
      await tester.pumpAndSettle();
      expect(settings.pendingChallenge, isNull);
      expect(find.text('Challenge cancelled'), findsOneWidget);

      await tester.tap(find.byKey(const Key('challengeUndoAction')));
      await tester.pumpAndSettle();
      expect(settings.pendingChallenge, isNotNull);

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets(
      'ShareSessionDialog switches theme/language and surfaces unsupported copy status',
      (tester) async {
        await _ensureFonts(tester);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final copiedTexts = <String>[];
        await tester.pumpWidget(
          ToastificationWrapper(
            child: MaterialApp(
              theme: AppTheme.light,
              locale: const Locale('en'),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: ShareSessionDialog(
                  review: _sampleReview(withTarget: false),
                  stationCallsign: 'BG1XXX',
                  onCopyPng: (_) async => ShareCopyStatus.unsupported,
                  onCopyText: (t) async => copiedTexts.add(t),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to dark theme and Japanese language.
        await tester.tap(find.text('Night radio'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('shareLanguageDropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('日本語').last);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('shareCopyTextButton')),
        );
        await tester.tap(find.byKey(const Key('shareCopyTextButton')));
        await tester.pumpAndSettle();
        expect(copiedTexts.single, contains('スコア'));

        // Copy image returns unsupported -> shows warning toast without crashing.
        await tester.ensureVisible(
          find.byKey(const Key('shareCopyImageButton')),
        );
        await tester.tap(find.byKey(const Key('shareCopyImageButton')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Copying an image is unavailable here; use Save PNG instead.',
          ),
          findsOneWidget,
        );

        toastification.dismissAll(delayForAnimation: false);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('ChallengeStatusCapsule opens details popover and cancels', (
      tester,
    ) async {
      await _ensureFonts(tester);
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);
      final payload = SharePayload.fromReview(
        _sampleReview(withTarget: false),
        languageId: 'en',
        themeId: 'l',
        includeCallsign: true,
        includeChallengeTarget: false,
        stationCallsign: 'BA4YYY',
      );
      settings.armChallenge(PendingChallenge.fromPayload(payload));

      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [appSettingsProvider.overrideWithValue(settings)],
          child: ToastificationWrapper(
            child: MaterialApp(
              theme: AppTheme.light,
              locale: const Locale('en'),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Center(
                  child: ChallengeStatusCapsule(
                    pending: settings.pendingChallenge,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('BA4YYY · 14,280'), findsOneWidget);
      await tester.tap(find.byKey(const Key('challengeStatusCapsule')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('challengePanelCancel')), findsOneWidget);
      await tester.tap(find.byKey(const Key('challengePanelCancel')));
      await tester.pumpAndSettle();
      expect(settings.pendingChallenge, isNull);

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('active challenge capsule is read-only', (tester) async {
      await _ensureFonts(tester);
      final info = ChallengeDisplayInfo.fromActiveRun(
        TrainingRunMetadata(
          runId: 'live-challenge',
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'pileup',
          difficultyId: 'advanced',
          accentId: 'jp',
          questionSeed: 778899,
          audioSeed: 112233,
          configuredDurationMinutes: 15,
          challengeTarget: const ChallengeTarget(
            challengerCallsign: 'BA4YYY',
            score: 9870,
            qsoCount: 33,
            correctCount: 32,
            effectiveDurationSeconds: 900,
          ),
          startedAt: DateTime.utc(2026, 12, 13),
        ),
      );
      expect(info.isActive, isTrue);
      expect(info.pending, isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(child: ChallengeStatusCapsule(info: info)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('BA4YYY · 9,870'), findsOneWidget);
      await tester.tap(find.byKey(const Key('challengeStatusCapsule')));
      await tester.pumpAndSettle();

      expect(find.text('Challenge active'), findsOneWidget);
      expect(
        find.textContaining('locked to the challenge parameters'),
        findsWidgets,
      );
      expect(find.byKey(const Key('challengePanelCancel')), findsNothing);
      expect(
        find.text(
          'Contest, mode, difficulty, accent and duration are locked by the challenge.',
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('challenge delta copy matches the VS card', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final l10n = AppLocalizations.of(context);
                return Column(
                  children: [
                    Text(challengeDeltaLabel(l10n, 320)),
                    Text(challengeDeltaLabel(l10n, 0)),
                    Text(challengeDeltaLabel(l10n, -150)),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Ahead by 320 pts'), findsOneWidget);
      expect(find.text('Tie'), findsOneWidget);
      expect(find.text('Behind by 150 pts'), findsOneWidget);
    });
  });
}

bool _fontsReady = false;
Future<void> _ensureFonts(WidgetTester tester) async {
  if (_fontsReady) return;
  _fontsReady = true;
  await tester.runAsync(loadBundledTestFonts);
}

TrainingRunReview _sampleReview({
  required bool withTarget,
  int qsoCount = 48,
  int score = 14280,
}) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    runId: 'run-share-1',
    contestId: 'CQ-WW-SSB',
    contestName: 'CQ WW',
    modeId: 'run',
    difficultyId: 'standard',
    questionSeed: 123456,
    audioSeed: 654321,
    startedAt: DateTime.utc(2026, 12, 10, 14, 15),
    appVersion: '0.4.0',
    configuredDurationMinutes: 10,
    challengeTarget: withTarget
        ? const ChallengeTarget(
            challengerCallsign: 'BA4YYY',
            score: 13960,
            qsoCount: 46,
            correctCount: 44,
            effectiveDurationSeconds: 600,
            sourceAppVersion: '0.4.0',
          )
        : null,
  ),
  endedAt: DateTime.utc(2026, 12, 10, 14, 25),
  qsoCount: qsoCount,
  correctCount: qsoCount > 3 ? qsoCount - 3 : qsoCount,
  callsignErrors: qsoCount > 0 ? 2 : 0,
  exchangeErrors: qsoCount > 0 ? 1 : 0,
  score: score,
  duplicateCount: qsoCount > 0 ? 1 : 0,
  endReason: 'duration_elapsed',
  pauseCount: 1,
  pausedDuration: const Duration(seconds: 24),
);

/// Idle manager: the challenge dialog only asks whether a run is live.
class _ChallengeTestManager extends ContestManager {
  new({required super.contestDataManager});
}

/// Replaces the session review so the overlay can be driven without a run.
class _ReviewNotifier extends SessionReviewNotifier {
  @override
  TrainingRunReview? build() => null;

  /// Publishes [review] exactly like the manager's review stream does.
  TrainingRunReview push(TrainingRunReview review) => state = review;
}
