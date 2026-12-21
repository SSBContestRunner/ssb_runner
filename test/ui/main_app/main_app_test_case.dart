import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/share/web_challenge_query.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_app/deferred_ui_prefetch.dart';
import 'package:ssb_runner/ui/main_app/main_app.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings_select_field.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet.dart';
import 'package:toastification/toastification.dart';

import '../../helpers/main_app_harness.dart';
import '../test_fonts.dart';

bool _appFontsLoaded = false;

Future<void> _configureViewportAndFonts(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  if (_appFontsLoaded) {
    return;
  }
  _appFontsLoaded = true;
  await tester.runAsync(loadBundledTestFonts);
  // Flush the `fontsChange` transient frame callback scheduled by the
  // Flutter 3.50 engine; leaving `transientCallbackCount > 0` starves
  // `Priority.idle` tasks scheduled inside `runAsync`.
  await tester.pump();
}

/// Pumps [MainApp] under a root `ProviderScope` wired with [overrides].
Future<void> _pumpMainApp(WidgetTester tester, List<Override> overrides) {
  return tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: overrides,
      child: const MainApp(),
    ),
  );
}

/// Resolves the app's provider container through a mounted widget.
ProviderContainer _containerOf(WidgetTester tester, Type widgetType) {
  return ProviderScope.containerOf(
    tester.element(find.byType(widgetType)),
    listen: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData(<String, Object>{
          'setting_station_callsign': 'N1MM',
          'setting_training_duration_minutes': 5,
        });
    AppL10n.current = lookupAppLocalizations(const Locale('en'));
  });

  tearDown(() {
    PlatformCapabilities.resetForTesting();
    AppL10n.current = lookupAppLocalizations(const Locale('en'));
    boot.stage.value = null;
    log.setVerbose(verbose: false);
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  tearDownAll(computePool.dispose);

  testWidgets(
    'shows splash with boot stages then transitions to HomePage and starts audio monitor',
    (tester) async {
      await _configureViewportAndFonts(tester);

      final poolGate = Completer<void>();
      final harness = TestMainAppHarness(
        initComputePool: () => poolGate.future,
      );
      addTearDown(harness.dispose);

      await _pumpMainApp(tester, harness.providerOverrides);
      // First frame paints splash before the first-frame callback runs boot.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Preparing…'), findsOneWidget);

      await tester.pump();
      expect(harness.windowRevealed, 1);
      expect(harness.exitHooksInstalled, 1);
      expect(harness.testWindowCloseSchedules, 1);
      expect(harness.loggingBootstrapped, 1);

      const expectedLabels = <String, String>{
        'prefs_ready': 'Loading settings…',
        'worker_manager_init': 'Preparing background workers…',
        'db_ready': 'Opening local data…',
        'db_health': 'Opening local data…',
        'dxcc_loaded': 'Loading contest rules…',
        'callsign_loaded': 'Loading callsigns…',
        'soloud_init': 'Starting audio…',
      };
      for (final entry in expectedLabels.entries) {
        boot.stage.value = entry.key;
        await tester.pump();
        expect(find.text(entry.value), findsOneWidget);
      }

      poolGate.complete();
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(MainPage), findsOneWidget);
      expect(harness.audioMonitorStarts, 1);
      expect(harness.prefetchedSettings, hasLength(1));
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'continues booting when logging bootstrap fails and shows startup warning toast',
    (tester) async {
      await _configureViewportAndFonts(tester);

      final harness = TestMainAppHarness(
        bootstrapLogging: () => throw StateError('log dir read-only'),
        ensureDatabaseReady: () async => const DatabaseBootstrap(
          location: DatabaseLocation(
            directory: '/tmp/test',
            path: '/tmp/test/history.sqlite',
          ),
          warning: 'Using fallback storage location',
        ),
      );
      addTearDown(harness.dispose);

      await _pumpMainApp(tester, harness.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(MainPage), findsOneWidget);
      expect(find.text('Startup warning'), findsOneWidget);
      expect(
        find.textContaining('Using fallback storage location'),
        findsOneWidget,
      );

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('renders retryable storage failure on web and wires Retry', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);
    PlatformCapabilities.debugIsWebOverride = true;
    final harness = TestMainAppHarness(
      verifyDatabaseHealth: (_) async =>
          const DatabaseHealth(error: 'OPFS handle denied', persistent: false),
    );
    addTearDown(harness.dispose);

    await _pumpMainApp(tester, harness.providerOverrides);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('SSB Runner failed to start'), findsOneWidget);
    expect(
      find.textContaining('History storage could not be opened'),
      findsOneWidget,
    );
    expect(find.text('OPFS handle denied'), findsOneWidget);
    expect(find.text('Reload'), findsOneWidget);
    expect(find.text('Copy diagnostics'), findsOneWidget);
    expect(find.text('Export logs'), findsOneWidget);
    expect(harness.audioMonitorStarts, 0);

    await tester.tap(find.text('Reload'));
    await tester.pump();
    expect(harness.restartCalls, 1);
  });

  testWidgets('renders non-retryable generic startup failure without Retry', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);
    final harness = TestMainAppHarness(
      initComputePool: () => throw StateError('isolate failure'),
    );
    addTearDown(harness.dispose);

    await _pumpMainApp(tester, harness.providerOverrides);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('SSB Runner failed to start'), findsOneWidget);
    expect(find.text('Bad state: isolate failure'), findsNWidgets(2));
    expect(find.text('Reload'), findsNothing);
    expect(harness.audioMonitorStarts, 0);
  });

  testWidgets('starts audio on first pointer down when boot defers audio', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);

    final webHarness = TestMainAppHarness(startsAudioDuringBoot: () => false);
    addTearDown(webHarness.dispose);

    await _pumpMainApp(tester, webHarness.providerOverrides);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(webHarness.audioInitCalls, 0);

    await tester.tapAt(const Offset(20, 20));
    await tester.pump();
    expect(webHarness.audioInitCalls, 1);

    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
  });

  testWidgets('ignores pointer down audio init when boot starts audio', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);

    final nativeHarness = TestMainAppHarness();
    addTearDown(nativeHarness.dispose);
    await _pumpMainApp(tester, nativeHarness.providerOverrides);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(nativeHarness.audioInitCalls, 1);

    await tester.tapAt(const Offset(20, 20));
    await tester.pump();
    expect(nativeHarness.audioInitCalls, 1);

    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
  });

  testWidgets(
    'shows maintenance toasts, reloads fonts on language change, and updates theme',
    (tester) async {
      await _configureViewportAndFonts(tester);

      final harness = TestMainAppHarness(
        ensureDatabaseReady: () async => const DatabaseBootstrap(
          location: DatabaseLocation(
            directory: '/tmp/test',
            path: '/tmp/test/history.sqlite',
          ),
        ),
      );
      addTearDown(harness.dispose);

      await _pumpMainApp(tester, harness.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MainPage), findsOneWidget);

      // Backup reminder only fires on web.
      backupReminderRevision.value++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('First session saved'), findsNothing);

      PlatformCapabilities.debugIsWebOverride = true;
      backupReminderRevision.value++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('First session saved'), findsOneWidget);

      storagePressureRevision.value++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Browser storage is almost full'), findsOneWidget);

      final settings = _containerOf(tester, MainPage).read(appSettingsProvider)
        ..language = AppLanguage.japanese;
      await tester.pump();
      await tester.pump();
      expect(harness.loadedFontLocales, contains(const Locale('ja')));
      expect(find.text('今回の練習'), findsOneWidget);

      settings.themeMode = ThemeMode.dark;
      await tester.pump();
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'forwards platform exit request and aborts in-flight boot cleanly',
    (tester) async {
      await _configureViewportAndFonts(tester);
      final poolGate = Completer<void>();
      final harness = TestMainAppHarness(
        initComputePool: () => poolGate.future,
      );
      addTearDown(harness.dispose);

      await _pumpMainApp(tester, harness.providerOverrides);
      await tester.pump();

      final responseBytes = await TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            'flutter/platform',
            const JSONMethodCodec().encodeMethodCall(
              const MethodCall('System.requestAppExit'),
            ),
            (_) {},
          );
      final decoded = const JSONMethodCodec().decodeEnvelope(
        responseBytes!,
      ) as Map<Object?, Object?>;
      expect(decoded['response'], 'exit');
      expect(harness.exitRequests, 1);

      // Unblocking the pending boot step after exit leaves splash/aborted
      // without starting the audio monitor.
      poolGate.complete();
      await tester.pump();
      expect(harness.audioMonitorStarts, 0);

      // Disposing MainApp tears down the audio monitor.
      await tester.pumpWidget(const SizedBox.shrink());
      expect(harness.audioMonitorDisposals, 1);
    },
  );

  testWidgets('ignores maintenance warnings before first frame', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);
    var triggeredDuringInit = false;
    late final TestMainAppHarness harness;
    harness = TestMainAppHarness(
      ensureDatabaseReady: () async => const DatabaseBootstrap(
        location: DatabaseLocation(
          directory: '/tmp/test',
          path: '/tmp/test/history.sqlite',
        ),
      ),
    );
    addTearDown(harness.dispose);

    final base = harness.bootstrap;
    final bundle = MainAppBootstrap(
      runtime: base.runtime,
      media: base.media,
      host: AppHostBootstrap(
        window: AppWindowBootstrap(
          createGeometry: base.host.window.createGeometry,
          revealWindow: base.host.window.revealWindow,
          scheduleTestWindowClose: () {
            // initState has registered the listener, but the first-frame
            // callback that flips `_uiReady` has not run yet.
            triggeredDuringInit = true;
            storagePressureRevision.value++;
          },
        ),
        exit: base.host.exit,
        process: base.host.process,
      ),
      ui: base.ui,
    );

    await _pumpMainApp(tester, [
      appBootstrapProvider.overrideWithValue(bundle),
    ]);
    expect(triggeredDuringInit, isTrue);
    expect(find.text('Browser storage is almost full'), findsNothing);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Browser storage is almost full'), findsNothing);

    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
  });

  test('MainAppBootstrap default pure factories construct dependencies', () {
    const bundle = MainAppBootstrap();
    final harness = TestMainAppHarness();
    addTearDown(harness.dispose);

    expect(bundle.media.engine.createAudioLoader(), isA<AudioLoader>());
    expect(
      bundle.runtime.catalog.createCallsignLoader(),
      isA<CallsignLoader>(),
    );
    expect(
      bundle.runtime.catalog.createDxccManager(harness.database),
      isA<DxccManager>(),
    );
    expect(bundle.host.window.createGeometry(), isNotNull);
    expect(bundle.media.monitor.startsAudioDuringBoot(), isTrue);
    expect(bundle.host.process.takeWebChallengeQuery().present, isFalse);
  });

  test('MainAppBootstrap default audio player factory can be invoked', () {
    const bundle = MainAppBootstrap();
    final player = bundle.media.engine.createAudioPlayer();
    expect(player, isA<AudioPlayer>());
  });

  testWidgets(
    'MainPage resolves ContestManager and ContestTimer from providers',
    (tester) async {
      await _configureViewportAndFonts(tester);

      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);

      await _pumpMainApp(tester, harness.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(MainPage), findsOneWidget);
      final container = _containerOf(tester, MainPage);
      expect(container.read(contestManagerProvider), isA<ContestManager>());
      expect(container.read(contestTimerProvider), isA<ContestTimer>());
      expect(tester.takeException(), isNull);

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
    },
  );

  test(
    'requestAppExitWithBootstrap runs exit cleanup and logs errors',
    () async {
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      final tracker = AudioInitTracker();

      final response = await requestAppExitWithBootstrap(
        harness.bootstrap,
        tracker,
      );
      expect(response, AppExitResponse.exit);
      expect(harness.audioMonitorStops, 1);
      expect(harness.audioDeinitCalls, 1);
      expect(harness.computePoolDisposals, 1);
      expect(harness.logsFlushed, 1);

      final failing = MainAppBootstrap(
        runtime: AppRuntimeBootstrap(
          logging: AppLoggingBootstrap(
            flushLogs: () async => throw StateError('flush boom'),
          ),
        ),
        media: AppMediaBootstrap(
          engine: AppAudioBootstrap(deinitAudio: () async {}),
          monitor: AppAudioMonitorBootstrap(stopAudioMonitor: () {}),
        ),
        host: AppHostBootstrap(
          process: AppProcessBootstrap(
            disposeComputePool: () async => throw StateError('pool boom'),
          ),
        ),
      );
      final failingResponse = await requestAppExitWithBootstrap(
        failing,
        AudioInitTracker(),
      );
      expect(failingResponse, AppExitResponse.exit);
    },
  );

  testWidgets(
    'prefetchDeferredUiForSettings schedules idle warm-up across seed modes',
    (tester) async {
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs)
        ..incomingAccent = IncomingAccent.uk;
      final warmUps = <AudioWarmUpRequest>[];
      // A seam instead of the real prewarmer: a genuine render keeps a
      // background isolate alive past the last test, which makes the suite
      // flaky ("failed after test completion") under a loaded runner.
      final beds = <(ResolvedDifficulty, int)>[];
      Future<void> prefetch() => prefetchDeferredUiForSettings(
        settings,
        audioLoader: () => _RecordingAudioLoader(warmUps),
        prepareNoiseBed: (difficulty, audioSeed) async {
          beds.add((difficulty, audioSeed));
        },
      );

      await tester.runAsync(() async {
        // Null settings skips audio/bed warmup.
        await prefetchDeferredUiForSettings(null);
        expect(beds, isEmpty);

        // Armed replay uses replay.audioSeed.
        settings.armReplay(
          PendingReplay(
            runId: 'r-1',
            session: const TrainingSession(
              contestId: 'CQ-WW-SSB',
              contestName: 'CQ WW SSB',
              modeId: 'run',
              difficultyId: 'standard',
            ),
            seeds: const TrainingSeeds(questionSeed: 101, audioSeed: 202),
            armedAtUtc: DateTime.utc(2026, 12),
          ),
        );
        await prefetch();
        // The second stage is chained on the first one, so it only starts once
        // the default-accent warm-up has finished.
        expect(warmUps.map((request) => request.progress.stage), <String>[
          'idle_primary',
          'idle_secondary',
        ]);
        expect(warmUps.first.accentDirs, <String>['Global', 'UK']);
        expect(warmUps.last.concurrency, 2);
        expect(warmUps.last.accentDirs, isNot(contains('UK')));
        expect(warmUps.last.accentDirs, contains('CN'));
        expect(beds.single.$2, 202);
        expect(beds.single.$1.identity.presetId, 'standard');

        // Pending one-shot audio seed branch.
        settings
          ..clearPendingReplay()
          ..pendingAudioSeed = 303;
        await prefetch();
        expect(beds.last.$2, 303);

        // Locked audio seed fallback branch (both audioSeed set and null).
        settings
          ..pendingAudioSeed = null
          ..lockAudioSeed = true
          ..audioSeed = null
          ..questionSeed = 404;
        await prefetch();
        expect(beds.last.$2, 404);

        // A locked seed with no pinned value leaves nothing to warm up.
        final before = beds.length;
        settings.questionSeed = null;
        await prefetch();
        expect(beds.length, before);

        // Unlocked default random seed branch.
        settings.lockAudioSeed = false;
        await prefetch();
        expect(beds.length, before + 1);
        expect(beds.last.$1.identity.presetId, settings.difficulty.id);
      });

      // Every seed mode resolves a warm-up without surfacing an error.
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'default noise warm-up forwards the selected difficulty and locked seed',
    (tester) async {
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs)
        ..difficulty = TrainingDifficulty.advanced
        ..lockAudioSeed = true
        ..audioSeed = 4242;
      final beds = <(ResolvedDifficulty, int)>[];
      debugNoiseBedPrepareOverride = (difficulty, audioSeed) async {
        beds.add((difficulty, audioSeed));
      };
      addTearDown(() => debugNoiseBedPrepareOverride = null);

      await tester.runAsync(() async {
        await prefetchDeferredUiForSettings(
          settings,
          audioLoader: () => _RecordingAudioLoader(<AudioWarmUpRequest>[]),
        );
      });

      expect(beds, hasLength(1));
      expect(beds.single.$1.identity.presetId, 'advanced');
      expect(beds.single.$2, 4242);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('arms valid web challenge query and warns on invalid query', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);
    final payload = SharePayload(
      session: const ShareSession(
        contestId: 'CQ-WPX',
        modeId: 'pileup',
        difficultyId: 'advanced',
      ),
      setup: const TrainingSetup(
        seeds: TrainingSeeds(questionSeed: 42, audioSeed: 4242),
        accentId: 'jp',
        durationMinutes: 15,
      ),
      result: ShareResult(
        tally: const TrainingRunTally(
          score: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
          errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
        ),
        effectiveDurationSeconds: 900,
        timing: ShareTiming(endedAtUtc: DateTime.utc(2026, 12, 10, 12)),
      ),
      origin: const ShareOrigin(presentation: SharePresentation()),
    );

    MainAppBootstrap buildBundle(
      TestMainAppHarness harness,
      WebChallengeQuery query,
    ) {
      final base = harness.bootstrap;
      return MainAppBootstrap(
        runtime: base.runtime,
        media: base.media,
        host: AppHostBootstrap(
          window: base.host.window,
          exit: base.host.exit,
          process: AppProcessBootstrap(
            restartApplication: base.host.process.restartApplication,
            initComputePool: base.host.process.initComputePool,
            disposeComputePool: base.host.process.disposeComputePool,
            web: AppWebEntryBootstrap(takeWebChallengeQuery: () => query),
          ),
        ),
        ui: base.ui,
      );
    }

    final invalidHarness = TestMainAppHarness();
    addTearDown(invalidHarness.dispose);
    await _pumpMainApp(tester, [
      appBootstrapProvider.overrideWithValue(
        buildBundle(invalidHarness, const WebChallengeQuery(present: true)),
      ),
    ]);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(AppL10n.current.shareWebChallengeFailed), findsOneWidget);
    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final validHarness = TestMainAppHarness();
    addTearDown(validHarness.dispose);
    await _pumpMainApp(tester, [
      appBootstrapProvider.overrideWithValue(
        buildBundle(
          validHarness,
          WebChallengeQuery(present: true, payload: payload),
        ),
      ),
    ]);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(AppL10n.current.shareWebChallengeLoaded), findsOneWidget);
    final settings = _containerOf(tester, MainPage).read(appSettingsProvider);
    expect(settings.pendingChallenge?.questionSeed, 42);

    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
  });

  testWidgets('previews a web share fragment and confirms only accepted tokens', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);
    // Sample A from test/fixtures/share_protocol/samples.json.
    const token =
        'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';

    MainAppBootstrap buildBundle(
      TestMainAppHarness harness, {
      required WebShareFragment fragment,
      required void Function() onConfirm,
      required void Function() onQuery,
    }) {
      final base = harness.bootstrap;
      return MainAppBootstrap(
        runtime: base.runtime,
        media: base.media,
        host: AppHostBootstrap(
          window: base.host.window,
          exit: base.host.exit,
          process: AppProcessBootstrap(
            restartApplication: base.host.process.restartApplication,
            initComputePool: base.host.process.initComputePool,
            disposeComputePool: base.host.process.disposeComputePool,
            web: AppWebEntryBootstrap(
              takeWebChallengeQuery: () {
                onQuery();
                return WebChallengeQuery.absent;
              },
              takeWebShareFragment: () => fragment,
              confirmWebShareFragment: onConfirm,
            ),
          ),
        ),
        ui: base.ui,
      );
    }

    Future<void> unmount() async {
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    for (final scenario in [
      (label: 'invalid', fragment: const WebShareFragment(raw: 'not-a-token')),
      (label: 'conflict', fragment: const WebShareFragment(conflict: true)),
    ]) {
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      var confirms = 0;
      var queries = 0;
      await _pumpMainApp(tester, [
        appBootstrapProvider.overrideWithValue(
          buildBundle(
            harness,
            fragment: scenario.fragment,
            onConfirm: () => confirms++,
            onQuery: () => queries++,
          ),
        ),
      ]);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.text(AppL10n.current.shareWebChallengeFailed),
        findsOneWidget,
        reason: scenario.label,
      );
      expect(find.byKey(const Key('shareProtocolPreviewDialog')), findsNothing);
      expect(confirms, 0, reason: scenario.label);
      expect(queries, 0, reason: scenario.label);
      await unmount();
    }

    final validHarness = TestMainAppHarness();
    addTearDown(validHarness.dispose);
    var confirms = 0;
    var queries = 0;
    await _pumpMainApp(tester, [
      appBootstrapProvider.overrideWithValue(
        buildBundle(
          validHarness,
          fragment: const WebShareFragment(raw: token),
          onConfirm: () => confirms++,
          onQuery: () => queries++,
        ),
      ),
    ]);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('shareProtocolPreviewDialog')), findsOneWidget);
    expect(find.text(AppL10n.current.shareWebChallengeLoaded), findsOneWidget);
    expect(confirms, 1);
    expect(queries, 0);
    final settings = _containerOf(tester, MainPage).read(appSettingsProvider);
    expect(settings.pendingChallenge, isNull);
    await tester.tap(find.byKey(const Key('shareProtocolClose')));
    await tester.pump();
    await unmount();
  });

  group('locale switch font gating', () {
    testWidgets('holds the locale until the CJK font is ready', (tester) async {
      await _configureViewportAndFonts(tester);
      final fontGate = Completer<void>();
      final gated = TestMainAppHarness(loadFonts: (locale) => fontGate.future);
      addTearDown(gated.dispose);
      await _pumpMainApp(tester, gated.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MainPage), findsOneWidget);
      expect(find.text('This session'), findsOneWidget);

      _containerOf(tester, MainPage).read(appSettingsProvider).language =
          AppLanguage.simplifiedChinese;
      await tester.pump();

      // The font is still downloading, so the locale and visible text stay
      // English: no blank frame and no garbled fallback.
      final waiting = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(waiting.locale, isNull);
      expect(find.text('This session'), findsOneWidget);
      expect(find.text('本次练习'), findsNothing);

      fontGate.complete();
      await tester.pumpAndSettle();
      final switched = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(
        switched.locale,
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      );
      expect(find.text('本次练习'), findsOneWidget);
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
    });

    testWidgets('does not let a stale font load overwrite a newer language', (
      tester,
    ) async {
      await _configureViewportAndFonts(tester);
      final zhGate = Completer<void>();
      final jaGate = Completer<void>();
      final gated = TestMainAppHarness(
        loadFonts: (locale) =>
            locale.languageCode == 'zh' ? zhGate.future : jaGate.future,
      );
      addTearDown(gated.dispose);
      await _pumpMainApp(tester, gated.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final settings = _containerOf(tester, MainPage).read(appSettingsProvider)
        // Start a switch to Simplified Chinese, then supersede it with
        // Japanese while the first font download is still pending.
        ..language = AppLanguage.simplifiedChinese;
      await tester.pump();
      settings.language = AppLanguage.japanese;
      await tester.pump();

      // The newer switch finishes first.
      jaGate.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('ja'),
      );

      // The stale Simplified Chinese load finishing later must not revert.
      zhGate.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('ja'),
      );
      expect(find.text('今回の練習'), findsOneWidget);
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
    });

    testWidgets('takes the synchronous fast path for a loaded locale', (
      tester,
    ) async {
      await _configureViewportAndFonts(tester);
      final gated = TestMainAppHarness();
      addTearDown(gated.dispose);
      await _pumpMainApp(tester, gated.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final settings = _containerOf(tester, MainPage).read(appSettingsProvider)
        ..language = AppLanguage.japanese;
      await tester.pumpAndSettle();
      expect(
        gated.loadedFontLocales.where((l) => l == const Locale('ja')).length,
        1,
      );

      // Switch away and back; the font is cached, so no second download and
      // the locale applies on the first frame.
      settings.language = AppLanguage.english;
      await tester.pumpAndSettle();
      settings.language = AppLanguage.japanese;
      await tester.pump();
      expect(
        gated.loadedFontLocales.where((l) => l == const Locale('ja')).length,
        1,
      );
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('ja'),
      );
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
    });

    testWidgets(
      'system locale changes resolve platform locales and load fonts',
      (tester) async {
        await _configureViewportAndFonts(tester);
        tester.binding.platformDispatcher.localesTestValue = const [
          Locale('en'),
        ];
        addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
        final harness = TestMainAppHarness();
        addTearDown(harness.dispose);
        await _pumpMainApp(tester, harness.providerOverrides);
        await tester.pumpAndSettle();

        final settings = _containerOf(
          tester,
          MainPage,
        ).read(appSettingsProvider);
        expect(settings.language, AppLanguage.auto);
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
          isNull,
        );

        tester.binding.platformDispatcher.localesTestValue = const [
          Locale('ja'),
        ];
        tester.binding.handleLocaleChanged();
        await tester.pumpAndSettle();

        expect(harness.loadedFontLocales, contains(const Locale('ja')));
        expect(find.text('今回の練習'), findsOneWidget);
        toastification.dismissAll(delayForAnimation: false);
        await tester.pump(const Duration(seconds: 12));
        await tester.pump();
      },
    );
  });

  group('settings sheet live locale refresh', () {
    Future<void> tapTab(WidgetTester tester, String label) async {
      final tab = find.descendant(
        of: find.byType(TabBar),
        matching: find.text(label),
      );
      await tester.tap(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> openDrawerAndMountTabs(WidgetTester tester) async {
      // Open via the top-bar button's context: the tooltip itself is covered
      // by the toast overlay in the test, so a direct tap cannot hit-test.
      final buttonContext = tester.element(find.byTooltip('Settings'));
      unawaited(showSettingsSheet(buttonContext));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Settings'), findsOneWidget);
      // Visit every tab so all four pages are mounted in the IndexedStack.
      for (final tab in const <String>[
        'Training',
        'Audio',
        'System',
        'Contest & station',
      ]) {
        await tapTab(tester, tab);
      }
    }

    Future<void> switchLanguage(
      WidgetTester tester,
      String label, {
      String systemTabLabel = 'System',
    }) async {
      await tapTab(tester, systemTabLabel);
      await tester.tap(find.byType(SettingsSelectField<AppLanguage>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(label).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Finder selectedText<T>(String label) => find.descendant(
      of: find.byType(SettingsSelectField<T>),
      matching: find.text(label),
    );

    Finder difficultyOption(String label) => find.descendant(
      of: find.byType(DifficultySegmented<String>),
      matching: find.text(label),
    );

    testWidgets('refreshes mounted selectors when switching to Chinese', (
      tester,
    ) async {
      await _configureViewportAndFonts(tester);
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      await _pumpMainApp(tester, harness.providerOverrides);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MainPage), findsOneWidget);
      // The boot warning toast would otherwise cover the drawer's tab bar.
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump();

      await openDrawerAndMountTabs(tester);
      // English baseline on the mounted selectors.
      await tapTab(tester, 'Training');
      expect(difficultyOption('Standard'), findsOneWidget);
      await tapTab(tester, 'Audio');
      expect(selectedText<IncomingAccent>('Auto'), findsOneWidget);
      expect(selectedText<PhonicType>('Standard'), findsOneWidget);

      await switchLanguage(tester, '简体中文');

      // Without closing the drawer or re-tapping any selector, every mounted
      // tab repaints with the new localization in the same frame.
      expect(find.text('系统').hitTestable(), findsOneWidget);
      await tapTab(tester, '训练');
      expect(difficultyOption('标准'), findsOneWidget);
      expect(difficultyOption('Standard'), findsNothing);
      await tapTab(tester, '音频');
      expect(selectedText<IncomingAccent>('自动'), findsOneWidget);
      expect(selectedText<IncomingAccent>('Auto'), findsNothing);
      expect(selectedText<PhonicType>('标准'), findsOneWidget);
      await tapTab(tester, '比赛与电台');
      expect(find.text('59 序号'), findsOneWidget);

      // Switching back to English restores every label immediately.
      await switchLanguage(tester, 'English', systemTabLabel: '系统');
      await tapTab(tester, 'Training');
      expect(difficultyOption('Standard'), findsOneWidget);
      await tapTab(tester, 'Audio');
      expect(selectedText<IncomingAccent>('Auto'), findsOneWidget);
      expect(selectedText<PhonicType>('Standard'), findsOneWidget);
      await tapTab(tester, 'Contest & station');
      expect(find.text('59 #'), findsOneWidget);

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
    });
  });
}

/// Records warm-up requests instead of decoding real clips, so the two-stage
/// idle warm-up is observable without touching the asset bundle.
class _RecordingAudioLoader extends AudioLoader {
  new(this.requests);

  final List<AudioWarmUpRequest> requests;

  @override
  Future<void> warmUp(AudioWarmUpRequest request) async {
    requests.add(request);
  }
}
