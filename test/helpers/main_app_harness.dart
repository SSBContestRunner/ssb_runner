import 'dart:async';
import 'dart:ui' show AppExitResponse, Locale;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';

class FakeDxccManager extends DxccManager {
  new({required super.database, this.onLoad});

  Future<void> Function()? onLoad;
  int loadCalls = 0;

  @override
  Future<void> loadDxcc() {
    loadCalls++;
    return onLoad?.call() ?? Future<void>.value();
  }
}

class FakeCallsignLoader extends CallsignLoader {
  new({this.onLoad});

  Future<void> Function()? onLoad;
  int loadCalls = 0;

  @override
  Future<void> loadCallsigns() {
    loadCalls++;
    return onLoad?.call() ?? Future<void>.value();
  }
}

/// Captures calls made by `MainApp` and `MainAppBootCubit` without touching
/// native audio, windowing, database files, or process exit.
class TestMainAppHarness {
  new({
    this.dxccOnLoad,
    this.callsignOnLoad,
    Future<void> Function()? bootstrapLogging,
    Future<DatabaseBootstrap> Function()? ensureDatabaseReady,
    Future<DatabaseHealth> Function(AppDatabase database)? verifyDatabaseHealth,
    Future<bool> Function()? initAudio,
    bool Function()? startsAudioDuringBoot,
    Future<AppExitResponse> Function(
      MainAppBootstrap bootstrap,
      AudioInitTracker audio,
    )?
    requestAppExit,
    Future<void> Function()? restartApplication,
    Future<void> Function(Locale locale)? loadFonts,
    bool Function(Locale locale)? areFontsLoaded,
    Future<void> Function()? initComputePool,
    Duration databaseHealthTimeout = const Duration(seconds: 10),
  }) {
    database = AppDatabase(NativeDatabase.memory());
    dxccManager = FakeDxccManager(database: database, onLoad: dxccOnLoad);
    callsignLoader = FakeCallsignLoader(onLoad: callsignOnLoad);
    geometry = WindowGeometryController();

    bootstrap = MainAppBootstrap(
      runtime: AppRuntimeBootstrap(
        storage: AppStorageBootstrap(
          createDatabase: () => database,
          ensureDatabaseReady:
              ensureDatabaseReady ??
              () async => const DatabaseBootstrap(
                location: DatabaseLocation(
                  directory: '/tmp/test',
                  path: '/tmp/test/history.sqlite',
                ),
              ),
          verifyDatabaseHealth:
              verifyDatabaseHealth ?? (_) async => const DatabaseHealth(),
        ),
        logging: AppLoggingBootstrap(
          bootstrapLogging: () async {
            loggingBootstrapped++;
            await (bootstrapLogging ?? () async {})();
          },
          flushLogs: () async {
            logsFlushed++;
          },
        ),
        catalog: AppCatalogBootstrap(
          createCallsignLoader: () => callsignLoader,
          createDxccManager: (_) => dxccManager,
          databaseHealthTimeout: databaseHealthTimeout,
        ),
      ),
      media: AppMediaBootstrap(
        engine: AppAudioBootstrap(
          createAudioPlayer: AudioPlayer.new,
          initAudio: () async {
            audioInitCalls++;
            return await (initAudio ?? () async => true)();
          },
          deinitAudio: () async {
            audioDeinitCalls++;
          },
        ),
        monitor: AppAudioMonitorBootstrap(
          startsAudioDuringBoot: startsAudioDuringBoot ?? () => true,
          startAudioMonitor: () {
            audioMonitorStarts++;
          },
          stopAudioMonitor: () {
            audioMonitorStops++;
          },
          disposeAudioMonitor: () {
            audioMonitorDisposals++;
          },
        ),
      ),
      host: AppHostBootstrap(
        window: AppWindowBootstrap(
          createGeometry: () => geometry,
          revealWindow: () async {
            windowRevealed++;
          },
          scheduleTestWindowClose: () {
            testWindowCloseSchedules++;
          },
        ),
        exit: AppExitBootstrap(
          installExitHooks: ({required onPageHide}) {
            exitHooksInstalled++;
            installedOnPageHide = onPageHide;
          },
          requestAppExit: (bundle, audio) {
            exitRequests++;
            lastExitAudio = audio;
            if (requestAppExit != null) {
              return requestAppExit(bundle, audio);
            }
            return Future<AppExitResponse>.syncValue(AppExitResponse.exit);
          },
        ),
        process: AppProcessBootstrap(
          restartApplication: () async {
            restartCalls++;
            await (restartApplication ?? () async {})();
          },
          initComputePool: () async {
            computePoolInits++;
            await (initComputePool ?? () async {})();
          },
          disposeComputePool: () async {
            computePoolDisposals++;
          },
        ),
      ),
      ui: UiBootHooks(
        loadFonts: (locale) async {
          loadedFontLocales.add(locale);
          await (loadFonts ?? (_) async {})(locale);
          _loadedFontLocales.add(locale);
        },
        areFontsLoaded:
            areFontsLoaded ??
            (locale) =>
                appFontScriptForLocale(locale) == AppFontScript.latin ||
                _loadedFontLocales.contains(locale),
        prefetchDeferredUi: (settings) async {
          prefetchedSettings.add(settings);
        },
      ),
    );
  }

  final Future<void> Function()? dxccOnLoad;
  final Future<void> Function()? callsignOnLoad;

  late final AppDatabase database;
  late final FakeDxccManager dxccManager;
  late final FakeCallsignLoader callsignLoader;
  late final WindowGeometryController geometry;
  late final MainAppBootstrap bootstrap;

  int loggingBootstrapped = 0;
  int logsFlushed = 0;
  int audioInitCalls = 0;
  int audioDeinitCalls = 0;
  int windowRevealed = 0;
  int exitHooksInstalled = 0;
  AsyncAction? installedOnPageHide;
  int exitRequests = 0;
  AudioInitTracker? lastExitAudio;
  int testWindowCloseSchedules = 0;
  int audioMonitorStarts = 0;
  int audioMonitorStops = 0;
  int audioMonitorDisposals = 0;
  int restartCalls = 0;
  final List<Locale> loadedFontLocales = <Locale>[];
  final Set<Locale> _loadedFontLocales = <Locale>{};
  int computePoolInits = 0;
  int computePoolDisposals = 0;
  final List<AppSettings?> prefetchedSettings = <AppSettings?>[];

  /// Wires the harness bootstrap into a root `ProviderScope`.
  List<Override> get providerOverrides => <Override>[
    appBootstrapProvider.overrideWithValue(bootstrap),
  ];

  Future<void> dispose() async {
    await database.close();
  }
}
