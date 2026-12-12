import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/multi_tab/multi_tab_status.dart';
import 'package:ssb_runner/platform/share/web_challenge_query.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/main_app/home_page.dart';
import 'package:ssb_runner/ui/main_app/main_app.dart';
import 'package:ssb_runner/ui/main_app/main_app_bootstrap.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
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
    log.setVerbose(false);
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

      await tester.pumpWidget(MainApp(bootstrap: harness.bootstrap));
      // First frame paints splash before _BootGate runs its post-frame boot.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Preparing…'), findsOneWidget);

      await tester.pump();
      expect(harness.windowRevealed, 1);
      expect(harness.exitHooksInstalled, 1);
      expect(harness.multiTabMonitorStarts, 1);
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
          directory: '/tmp/test',
          path: '/tmp/test/history.sqlite',
          fallbackIndex: 0,
          warning: 'Using fallback storage location',
        ),
      );
      addTearDown(harness.dispose);

      await tester.pumpWidget(MainApp(bootstrap: harness.bootstrap));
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

    await tester.pumpWidget(MainApp(bootstrap: harness.bootstrap));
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

    await tester.pumpWidget(MainApp(bootstrap: harness.bootstrap));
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

    await tester.pumpWidget(MainApp(bootstrap: webHarness.bootstrap));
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
    await tester.pumpWidget(MainApp(bootstrap: nativeHarness.bootstrap));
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
          directory: '/tmp/test',
          path: '/tmp/test/history.sqlite',
          fallbackIndex: 0,
        ),
      );
      addTearDown(harness.dispose);

      await tester.pumpWidget(MainApp(bootstrap: harness.bootstrap));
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

      multiTabRevision.value++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('SSB Runner is open in another tab'), findsOneWidget);

      final homeContext = tester.element(find.byType(MainPage));
      final settings = homeContext.read<AppSettings>()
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

      await tester.pumpWidget(MainApp(bootstrap: harness.bootstrap));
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
        directory: '/tmp/test',
        path: '/tmp/test/history.sqlite',
        fallbackIndex: 0,
      ),
    );
    addTearDown(harness.dispose);

    final bundle = MainAppBootstrap(
      createDatabase: harness.bootstrap.createDatabase,
      createAudioLoader: harness.bootstrap.createAudioLoader,
      createAudioPlayer: harness.bootstrap.createAudioPlayer,
      createCallsignLoader: harness.bootstrap.createCallsignLoader,
      createDxccManager: harness.bootstrap.createDxccManager,
      createGeometry: harness.bootstrap.createGeometry,
      bootstrapLogging: harness.bootstrap.bootstrapLogging,
      flushLogs: harness.bootstrap.flushLogs,
      ensureDatabaseReady: harness.bootstrap.ensureDatabaseReady,
      verifyDatabaseHealth: harness.bootstrap.verifyDatabaseHealth,
      initAudio: harness.bootstrap.initAudio,
      deinitAudio: harness.bootstrap.deinitAudio,
      startsAudioDuringBoot: harness.bootstrap.startsAudioDuringBoot,
      revealWindow: harness.bootstrap.revealWindow,
      installExitHooks: harness.bootstrap.installExitHooks,
      requestAppExit: harness.bootstrap.requestAppExit,
      startMultiTabMonitor: harness.bootstrap.startMultiTabMonitor,
      scheduleTestWindowClose: () {
        // initState has registered the listener, but the first-frame callback
        // that flips `_uiReady` has not run yet.
        triggeredDuringInit = true;
        storagePressureRevision.value++;
      },
      startAudioMonitor: harness.bootstrap.startAudioMonitor,
      stopAudioMonitor: harness.bootstrap.stopAudioMonitor,
      disposeAudioMonitor: harness.bootstrap.disposeAudioMonitor,
      restartApplication: harness.bootstrap.restartApplication,
      loadFonts: harness.bootstrap.loadFonts,
      initComputePool: harness.bootstrap.initComputePool,
      disposeComputePool: harness.bootstrap.disposeComputePool,
      prefetchDeferredUi: harness.bootstrap.prefetchDeferredUi,
    );

    await tester.pumpWidget(MainApp(bootstrap: bundle));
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

    expect(bundle.createAudioLoader(), isA<AudioLoader>());
    expect(bundle.createCallsignLoader(), isA<CallsignLoader>());
    expect(bundle.createDxccManager(harness.database), isA<DxccManager>());
    expect(bundle.createGeometry(), isNotNull);
    expect(bundle.startsAudioDuringBoot(), isTrue);
    expect(bundle.takeWebChallengeQuery().present, isFalse);
  });

  test('MainAppBootstrap default audio player factory can be invoked', () {
    const bundle = MainAppBootstrap();
    final player = bundle.createAudioPlayer();
    expect(player, isA<AudioPlayer>());
  });

  testWidgets('HomePage wires ContestManager and wraps MainPage', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);

    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs);
    final harness = TestMainAppHarness();
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AppDatabase>.value(value: harness.database),
              RepositoryProvider<AudioLoader>(
                create: (_) => harness.bootstrap.createAudioLoader(),
              ),
              RepositoryProvider<AudioPlayer>(
                create: (_) => harness.bootstrap.createAudioPlayer(),
              ),
              RepositoryProvider<CallsignLoader>(
                create: (_) => harness.callsignLoader,
              ),
              RepositoryProvider<DxccManager>(
                create: (_) => harness.dxccManager,
              ),
            ],
            child: wrapWithAudioMonitor(HomePage(settings: settings)),
          ),
        ),
      ),
    );
    await tester.pump();

    final mainPageContext = tester.element(find.byType(MainPage));
    expect(mainPageContext.read<ContestManager>(), isNotNull);
    expect(mainPageContext.read<ContestTimer>(), isNotNull);
    expect(tester.takeException(), isNull);
  });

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
        stopAudioMonitor: () {},
        deinitAudio: () async {},
        disposeComputePool: () async => throw StateError('pool boom'),
        flushLogs: () async => throw StateError('flush boom'),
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
      addTearDown(noiseBedPrewarmer.cancel);

      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs)
        ..incomingAccent = IncomingAccent.uk;

      await tester.runAsync(() async {
        // Null settings skips audio/bed warmup.
        await prefetchDeferredUiForSettings(null);

        // Armed replay uses replay.audioSeed.
        settings.armReplay(
          PendingReplay(
            runId: 'r-1',
            contestId: 'CQ-WW-SSB',
            contestName: 'CQ WW SSB',
            modeId: 'run',
            difficultyId: 'standard',
            questionSeed: 101,
            audioSeed: 202,
            armedAtUtc: DateTime.utc(2026, 12),
          ),
        );
        await prefetchDeferredUiForSettings(settings);
        noiseBedPrewarmer.cancel();

        // Pending one-shot audio seed branch.
        settings
          ..clearPendingReplay()
          ..pendingAudioSeed = 303;
        await prefetchDeferredUiForSettings(settings);
        noiseBedPrewarmer.cancel();

        // Locked audio seed fallback branch (both audioSeed set and null).
        settings
          ..pendingAudioSeed = null
          ..lockAudioSeed = true
          ..audioSeed = null
          ..questionSeed = 404;
        await prefetchDeferredUiForSettings(settings);
        noiseBedPrewarmer.cancel();

        // Unlocked default random seed branch.
        settings.lockAudioSeed = false;
        await prefetchDeferredUiForSettings(settings);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
    },
  );

  testWidgets('arms valid web challenge query and warns on invalid query', (
    tester,
  ) async {
    await _configureViewportAndFonts(tester);
    final payload = SharePayload(
      contestId: 'CQ-WPX',
      modeId: 'pileup',
      difficultyId: 'advanced',
      accentId: 'jp',
      questionSeed: 42,
      audioSeed: 4242,
      durationMinutes: 15,
      score: 9870,
      qsoCount: 33,
      correctCount: 32,
      callsignErrors: 1,
      exchangeErrors: 0,
      effectiveDurationSeconds: 900,
      endedAtUtc: DateTime.utc(2026, 12, 10, 12),
    );

    MainAppBootstrap buildBundle(
      TestMainAppHarness harness,
      WebChallengeQuery query,
    ) => MainAppBootstrap(
      createDatabase: harness.bootstrap.createDatabase,
      createAudioLoader: harness.bootstrap.createAudioLoader,
      createAudioPlayer: harness.bootstrap.createAudioPlayer,
      createCallsignLoader: harness.bootstrap.createCallsignLoader,
      createDxccManager: harness.bootstrap.createDxccManager,
      createGeometry: harness.bootstrap.createGeometry,
      bootstrapLogging: harness.bootstrap.bootstrapLogging,
      flushLogs: harness.bootstrap.flushLogs,
      ensureDatabaseReady: harness.bootstrap.ensureDatabaseReady,
      verifyDatabaseHealth: harness.bootstrap.verifyDatabaseHealth,
      initAudio: harness.bootstrap.initAudio,
      deinitAudio: harness.bootstrap.deinitAudio,
      startsAudioDuringBoot: harness.bootstrap.startsAudioDuringBoot,
      revealWindow: harness.bootstrap.revealWindow,
      installExitHooks: harness.bootstrap.installExitHooks,
      requestAppExit: harness.bootstrap.requestAppExit,
      startMultiTabMonitor: harness.bootstrap.startMultiTabMonitor,
      scheduleTestWindowClose: harness.bootstrap.scheduleTestWindowClose,
      startAudioMonitor: harness.bootstrap.startAudioMonitor,
      stopAudioMonitor: harness.bootstrap.stopAudioMonitor,
      disposeAudioMonitor: harness.bootstrap.disposeAudioMonitor,
      restartApplication: harness.bootstrap.restartApplication,
      loadFonts: harness.bootstrap.loadFonts,
      initComputePool: harness.bootstrap.initComputePool,
      disposeComputePool: harness.bootstrap.disposeComputePool,
      prefetchDeferredUi: harness.bootstrap.prefetchDeferredUi,
      takeWebChallengeQuery: () => query,
    );

    final invalidHarness = TestMainAppHarness();
    addTearDown(invalidHarness.dispose);
    await tester.pumpWidget(
      MainApp(
        bootstrap: buildBundle(
          invalidHarness,
          const WebChallengeQuery(present: true),
        ),
      ),
    );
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
    await tester.pumpWidget(
      MainApp(
        bootstrap: buildBundle(
          validHarness,
          WebChallengeQuery(present: true, payload: payload),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(AppL10n.current.shareWebChallengeLoaded), findsOneWidget);
    final settings = tester.element(find.byType(MainPage)).read<AppSettings>();
    expect(settings.pendingChallenge?.questionSeed, 42);

    toastification.dismissAll(delayForAnimation: false);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
  });
}
