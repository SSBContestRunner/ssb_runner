import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/common/constants.dart';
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
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/challenge_accept_dialog.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/main_page/challenge_status_capsule.dart';
import 'package:ssb_runner/ui/main_page/training_review_overlay.dart';
import 'package:ssb_runner/ui/share/share_poster_formatters.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';
import 'package:ssb_runner/ui/share/share_poster_strings.dart';
import 'package:ssb_runner/ui/share/share_session_dialog.dart';
import 'package:ssb_runner/ui/share/share_session_types.dart';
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

  tearDown(resetSharePosterLogoForTesting);

  group('SharePosterPainter', () {
    test('QR keeps a four-module quiet zone at low error correction', () {
      // A 17-byte URL fits a 21x21 symbol only at the low correction level.
      final canvas = TestRecordingCanvas();
      paintQrCode(
        canvas,
        data: 'https://a.test/ab',
        rect: const Rect.fromLTWH(0, 0, 290, 290),
      );
      final modules = [
        for (final call in canvas.invocations)
          if (call.invocation.memberName == #drawRect)
            call.invocation.positionalArguments.first as Rect,
      ];
      expect(
        modules.reduce((a, b) => a.expandToInclude(b)),
        const Rect.fromLTWH(40, 40, 210, 210),
      );
    });

    test('brand mark draws the bundled logo instead of painted bars', () async {
      final logo = await loadSharePosterLogo();
      expect(logo.width, 512);
      expect(logo.height, 512);

      final painter = SharePosterPainter(
        model: SharePosterModel(
          payload: _posterPayload(),
          strings: SharePosterStrings(
            l10n: lookupAppLocalizations(const Locale('en')),
            fontScript: appFontScriptForLocale(const Locale('en')),
          ),
          showChallenge: false,
        ),
        style: const SharePosterStyle(theme: SharePosterTheme.light),
        logo: logo,
      );
      final canvas = TestRecordingCanvas();
      painter.paint(
        canvas,
        const Size(
          SharePosterPainter.posterWidth,
          SharePosterPainter.posterHeight,
        ),
      );
      final draws = canvas.invocations
          .where((call) => call.invocation.memberName == #drawImageRect)
          .toList();
      expect(draws, hasLength(1));
      final arguments = draws.single.invocation.positionalArguments;
      expect(arguments[0], same(logo));
      expect(arguments[2], const Rect.fromLTWH(21.33, 17.33, 25.33, 25.33));
      expect((arguments[3] as Paint).colorFilter, isNotNull);

      final beforeLogoLoad = TestRecordingCanvas();
      SharePosterPainter(model: painter.model, style: painter.style).paint(
        beforeLogoLoad,
        const Size(
          SharePosterPainter.posterWidth,
          SharePosterPainter.posterHeight,
        ),
      );
      expect(
        beforeLogoLoad.invocations.where(
          (call) => call.invocation.memberName == #drawImageRect,
        ),
        isEmpty,
      );
    });

    test('shouldRepaint reacts to a newly loaded logo image', () async {
      final logo = await loadSharePosterLogo();
      final base = SharePosterPainter(
        model: SharePosterModel(
          payload: _posterPayload(),
          strings: SharePosterStrings(
            l10n: lookupAppLocalizations(const Locale('en')),
            fontScript: appFontScriptForLocale(const Locale('en')),
          ),
          showChallenge: false,
        ),
        style: const SharePosterStyle(theme: SharePosterTheme.light),
      );
      final withLogo = SharePosterPainter(
        model: base.model,
        style: base.style,
        logo: logo,
      );
      final sameLogo = SharePosterPainter(
        model: base.model,
        style: base.style,
        logo: logo,
      );
      expect(withLogo.shouldRepaint(base), isTrue);
      expect(base.shouldRepaint(withLogo), isTrue);
      expect(withLogo.shouldRepaint(sameLogo), isFalse);
    });

    test('logo loading failure propagates and allows a retry', () async {
      resetSharePosterLogoForTesting();
      debugSharePosterLogoLoader = (_) async => throw StateError('missing');
      await expectLater(loadSharePosterLogo(), throwsStateError);
      debugSharePosterLogoLoader = null;
      final logo = await loadSharePosterLogo();
      expect(logo.width, 512);
    });

    test('concurrent logo loads share one in-flight request', () async {
      resetSharePosterLogoForTesting();
      var loadCount = 0;
      debugSharePosterLogoLoader = (key) {
        loadCount += 1;
        return rootBundle.load(key);
      };
      final first = loadSharePosterLogo();
      final second = loadSharePosterLogo();
      expect(loadCount, 1);
      final images = await Future.wait([first, second]);
      expect(identical(images[0], images[1]), isTrue);
      expect(loadCount, 1);
    });

    test('reset during an in-flight load discards the stale result', () async {
      resetSharePosterLogoForTesting();
      final gate = Completer<ByteData>();
      debugSharePosterLogoLoader = (_) => gate.future;
      final staleLoad = loadSharePosterLogo();
      resetSharePosterLogoForTesting();

      var laterLoads = 0;
      debugSharePosterLogoLoader = (key) {
        laterLoads += 1;
        return rootBundle.load(key);
      };
      final freshLoad = loadSharePosterLogo();
      gate.complete(await rootBundle.load('assets/logo/logo_mark.png'));

      final staleImage = await staleLoad;
      final freshImage = await freshLoad;
      expect(laterLoads, 1);
      expect(identical(staleImage, freshImage), isFalse);

      debugSharePosterLogoLoader = (_) async =>
          throw StateError('stale result poisoned the cache');
      expect(await loadSharePosterLogo(), same(freshImage));
    });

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
          preferences: SharePreferences(
            languageId: entry.key,
            themeId: 'l',
            includeCallsign: true,
            includeChallengeTarget: true,
          ),
          stationCallsign: 'BG1XXX',
        );
        final l10n = lookupAppLocalizations(entry.value);
        final fontScript = appFontScriptForLocale(entry.value);

        for (final theme in SharePosterTheme.values) {
          final painter = SharePosterPainter(
            model: SharePosterModel(
              payload: payload,
              strings: SharePosterStrings(l10n: l10n, fontScript: fontScript),
              showChallenge: true,
            ),
            style: SharePosterStyle(theme: theme),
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

    test('renders every end reason and both challenge outcomes', () async {
      await loadBundledTestFonts();
      final l10n = lookupAppLocalizations(const Locale('en'));

      Future<void> render(SharePayload payload) async {
        final painter = SharePosterPainter(
          model: SharePosterModel(
            payload: payload,
            strings: SharePosterStrings(
              l10n: l10n,
              fontScript: appFontScriptForLocale(const Locale('en')),
            ),
            showChallenge: true,
          ),
          style: const SharePosterStyle(theme: SharePosterTheme.dark),
        );
        final bytes = await painter.renderPng();
        expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      }

      // Every way a run can end has its own summary copy.
      for (final reason in const [
        'callsign_pool_exhausted',
        'replay_completed',
        'stopped_by_operator',
      ]) {
        await render(_posterPayload(endReason: reason));
      }
      // A token without an end reason still renders a completed line.
      await render(_withoutEndReason(_posterPayload()));
      // The VS strip has to distinguish behind and tied as well as ahead.
      await render(_posterPayload(withTarget: true, score: 9000));
      await render(_posterPayload(withTarget: true, score: 13960));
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
          preferences: const SharePreferences(
            languageId: 'en',
            themeId: 'l',
            includeCallsign: true,
            includeChallengeTarget: true,
          ),
          stationCallsign: 'BG1XXX',
        );
        final withoutVs = SharePayload.fromReview(
          _sampleReview(withTarget: true),
          preferences: const SharePreferences(
            languageId: 'en',
            themeId: 'l',
            includeCallsign: false,
            includeChallengeTarget: false,
          ),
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

  group('Share formatters and defaults', () {
    test('formatShareDuration switches to h:mm:ss above one hour', () {
      expect(formatShareDuration(65), '01:05');
      expect(formatShareDuration(3725), '1:02:05');
      expect(formatShareDuration(-1), '00:00');
      expect(formatShareNumber(-1234567), '-1,234,567');
      expect(formatShareNumber(0), '0');
    });

    test('SharePosterLanguage maps every Chinese script to a payload id', () {
      const traditional = Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
      );
      expect(
        SharePosterLanguage.fromLocale(traditional),
        SharePosterLanguage.traditionalChinese,
      );
      expect(
        SharePosterLanguage.fromLocale(
          const Locale.fromSubtags(languageCode: 'zh', countryCode: 'TW'),
        ),
        SharePosterLanguage.traditionalChinese,
      );
      expect(
        SharePosterLanguage.fromLocale(
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
        ),
        SharePosterLanguage.simplifiedChinese,
      );
      expect(
        SharePosterLanguage.fromLocale(const Locale('ja')),
        SharePosterLanguage.japanese,
      );
      expect(
        SharePosterLanguage.fromLocale(const Locale('de')),
        SharePosterLanguage.english,
      );
    });

    test('SharePosterStrings resolves the CJK family from the font script', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final latin = SharePosterStrings(
        l10n: l10n,
        fontScript: AppFontScript.latin,
      );
      expect(latin.needsCjk, isFalse);
      expect(latin.cjkFamily, qsoFontFamily);

      final japanese = SharePosterStrings(
        l10n: l10n,
        fontScript: AppFontScript.japanese,
      );
      expect(japanese.needsCjk, isTrue);
      expect(japanese.cjkFamily, japaneseCjkFontFamily);
    });

    test('the default share actions copy text through the clipboard', () async {
      final calls = <MethodCall>[];
      void setClipboardHandler(Future<Object?> Function(MethodCall)? handler) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, handler);
      }

      setClipboardHandler((call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => setClipboardHandler(null));

      await const ShareSessionActions().copyText('battle report');

      expect(calls.single.method, 'Clipboard.setData');
      expect(calls.single.arguments, containsPair('text', 'battle report'));
    });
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
      final copyDone = Completer<void>();
      final saveDone = Completer<void>();

      await tester.pumpWidget(
        ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ShareSessionDialog(
                session: ShareSessionInfo(
                  review: _sampleReview(withTarget: true),
                  stationCallsign: 'BG1XXX',
                  shareBaseUrl: 'https://s.ssbrunner.com',
                ),
                actions: ShareSessionActions(
                  copyPng: (bytes) async {
                    copiedPng = bytes;
                    if (!copyDone.isCompleted) copyDone.complete();
                    return ShareCopyStatus.copied;
                  },
                  savePng: ({required suggestedName, required bytes}) async {
                    savedName = suggestedName;
                    if (!saveDone.isCompleted) saveDone.complete();
                    return ShareSaveResult(displayName: suggestedName);
                  },
                  copyText: (text) async => copiedTexts.add(text),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(loadSharePosterLogo);
      await tester.pump();
      final afterPump = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<SharePosterPainter>()
          .single;
      expect(afterPump.logo, isNotNull);
      expect(find.byKey(const Key('shareWeChatQrCode')), findsOneWidget);
      expect(find.byKey(const Key('shareShowChallengeSwitch')), findsOneWidget);

      await tester.tap(find.byKey(const Key('shareCopyImageButton')));
      await _pumpUntil(
        tester,
        () => copyDone.isCompleted,
        description: 'share copy image callback',
      );
      await tester.pumpAndSettle();
      expect(copiedPng, isNotNull);
      expect(copiedPng!.length, greaterThan(1000));

      await tester.tap(find.byKey(const Key('shareSavePngButton')));
      await _pumpUntil(
        tester,
        () => saveDone.isCompleted,
        description: 'share save png callback',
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

    testWidgets('share dialog logs a logo load failure and keeps previewing', (
      tester,
    ) async {
      await _ensureFonts(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      resetSharePosterLogoForTesting();
      debugSharePosterLogoLoader = (_) async =>
          throw StateError('missing logo');

      await tester.pumpWidget(
        ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ShareSessionDialog(
                session: ShareSessionInfo(
                  review: _sampleReview(withTarget: false),
                ),
                actions: ShareSessionActions(copyText: (_) async {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final previewPainter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<SharePosterPainter>()
          .single;
      expect(previewPainter.logo, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      resetSharePosterLogoForTesting();
      await tester.runAsync(loadSharePosterLogo);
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
        preferences: const SharePreferences(
          languageId: 'en',
          themeId: 'l',
          includeCallsign: true,
          includeChallengeTarget: false,
        ),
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
        final unsupportedCopyDone = Completer<void>();
        await tester.pumpWidget(
          ToastificationWrapper(
            child: MaterialApp(
              theme: AppTheme.light,
              locale: const Locale('en'),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: ShareSessionDialog(
                  session: ShareSessionInfo(
                    review: _sampleReview(withTarget: false),
                    stationCallsign: 'BG1XXX',
                  ),
                  actions: ShareSessionActions(
                    copyPng: (_) async {
                      if (!unsupportedCopyDone.isCompleted) {
                        unsupportedCopyDone.complete();
                      }
                      return ShareCopyStatus.unsupported;
                    },
                    copyText: (t) async => copiedTexts.add(t),
                  ),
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
        await tester.pump();
        await tester.runAsync(() => loadAppFontsForLocale(const Locale('ja')));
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
        await _pumpUntil(
          tester,
          () => unsupportedCopyDone.isCompleted,
          description: 'unsupported copy image callback',
        );
        final unsupportedToast = find.text(
          'Copying an image is unavailable here; use Save PNG instead.',
        );
        await _pumpUntil(
          tester,
          () => unsupportedToast.evaluate().isNotEmpty,
          description: 'unsupported copy toast',
        );
        await tester.pumpAndSettle();
        expect(unsupportedToast, findsOneWidget);

        toastification.dismissAll(delayForAnimation: false);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('a narrow window stacks the actions pane below the preview', (
      tester,
    ) async {
      await _ensureFonts(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(520, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ShareSessionDialog(
                session: ShareSessionInfo(
                  review: _sampleReview(withTarget: false),
                  stationCallsign: 'BG1XXX',
                ),
                actions: ShareSessionActions(copyText: (_) async {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final previewTop = tester
          .getTopLeft(find.byKey(const Key('shareThemeSegmented')))
          .dy;
      final actionsTop = tester
          .getTopLeft(find.byKey(const Key('shareWeChatQrCode')))
          .dy;
      expect(
        actionsTop,
        greaterThan(previewTop),
        reason: 'below 660px the actions stack under the preview',
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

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
        preferences: const SharePreferences(
          languageId: 'en',
          themeId: 'l',
          includeCallsign: true,
          includeChallengeTarget: false,
        ),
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
          session: const TrainingSession(
            contestId: 'CQ-WPX',
            contestName: 'CQ WPX',
            modeId: 'pileup',
            difficultyId: 'advanced',
          ),
          environment: const TrainingRunEnvironment(
            seeds: TrainingSeeds(questionSeed: 778899, audioSeed: 112233),
            accentId: 'jp',
            configuredDurationMinutes: 15,
          ),
          start: TrainingRunStart(
            runId: 'live-challenge',
            startedAt: DateTime.utc(2026, 12, 13),
          ),
          challengeTarget: const ChallengeTarget(
            result: TrainingRunScore(
              score: 9870,
              qsoCount: 33,
              correctCount: 32,
            ),
            effectiveDurationSeconds: 900,
            challengerCallsign: 'BA4YYY',
          ),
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

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
  Duration timeout = const Duration(seconds: 10),
  Duration interval = const Duration(milliseconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    await tester.runAsync(() => Future<void>.delayed(interval));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    if (condition()) {
      return;
    }
    if (!DateTime.now().isBefore(deadline)) {
      fail('Timed out after $timeout waiting for $description');
    }
  }
}

bool _fontsReady = false;
Future<void> _ensureFonts(WidgetTester tester) async {
  if (_fontsReady) return;
  _fontsReady = true;
  await tester.runAsync(loadBundledTestFonts);
}

/// Payload of a share poster for the presentation case under test.
SharePayload _posterPayload({
  bool withTarget = false,
  int? score,
  String endReason = 'duration_elapsed',
}) => SharePayload.fromReview(
  _sampleReview(
    withTarget: withTarget,
    score: score ?? 14280,
    endReason: endReason,
  ),
  preferences: SharePreferences(
    languageId: 'en',
    themeId: 'l',
    includeCallsign: true,
    includeChallengeTarget: withTarget,
  ),
  stationCallsign: 'BG1XXX',
);

/// The same payload as an older token that carries no end reason at all.
SharePayload _withoutEndReason(SharePayload payload) => SharePayload(
  session: ShareSession(
    contestId: payload.contestId,
    modeId: payload.modeId,
    difficultyId: payload.difficultyId,
  ),
  setup: TrainingSetup(
    seeds: TrainingSeeds(
      questionSeed: payload.questionSeed,
      audioSeed: payload.audioSeed,
    ),
    durationMinutes: payload.durationMinutes,
    accentId: payload.accentId,
  ),
  result: ShareResult(
    tally: TrainingRunTally(
      score: TrainingRunScore(
        score: payload.score,
        qsoCount: payload.qsoCount,
        correctCount: payload.correctCount,
      ),
      errors: TrainingRunErrors(
        callsignErrors: payload.callsignErrors,
        exchangeErrors: payload.exchangeErrors,
      ),
      duplicateCount: payload.duplicateCount,
    ),
    effectiveDurationSeconds: payload.effectiveDurationSeconds,
    timing: ShareTiming(
      endedAtUtc: payload.endedAtUtc,
      pauseCount: payload.pauseCount,
      pausedSeconds: payload.pausedSeconds,
    ),
  ),
  origin: ShareOrigin(
    presentation: SharePresentation(
      languageId: payload.languageId,
      themeId: payload.themeId,
    ),
    callsign: payload.callsign,
    appVersion: payload.appVersion,
  ),
);

TrainingRunReview _sampleReview({
  required bool withTarget,
  int qsoCount = 48,
  int score = 14280,
  String endReason = 'duration_elapsed',
}) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: const TrainingSession(
      contestId: 'CQ-WW-SSB',
      contestName: 'CQ WW',
      modeId: 'run',
      difficultyId: 'standard',
    ),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 123456, audioSeed: 654321),
      configuredDurationMinutes: 10,
    ),
    start: TrainingRunStart(
      runId: 'run-share-1',
      startedAt: DateTime.utc(2026, 12, 10, 14, 15),
      appVersion: '0.4.0',
    ),
    challengeTarget: withTarget
        ? const ChallengeTarget(
            result: TrainingRunScore(
              score: 13960,
              qsoCount: 46,
              correctCount: 44,
            ),
            effectiveDurationSeconds: 600,
            challengerCallsign: 'BA4YYY',
            sourceAppVersion: '0.4.0',
          )
        : null,
  ),
  tally: TrainingRunTally(
    score: TrainingRunScore(
      score: score,
      qsoCount: qsoCount,
      correctCount: qsoCount > 3 ? qsoCount - 3 : qsoCount,
    ),
    errors: TrainingRunErrors(
      callsignErrors: qsoCount > 0 ? 2 : 0,
      exchangeErrors: qsoCount > 0 ? 1 : 0,
    ),
    duplicateCount: qsoCount > 0 ? 1 : 0,
  ),
  timing: TrainingRunTiming(
    endedAt: DateTime.utc(2026, 12, 10, 14, 25),
    endReason: endReason,
    pauseCount: 1,
    pausedDuration: const Duration(seconds: 24),
  ),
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
