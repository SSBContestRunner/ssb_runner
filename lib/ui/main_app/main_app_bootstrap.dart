import 'dart:async';
import 'dart:ui' show AppExitResponse, Locale;

import 'package:flutter/foundation.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/logging_bootstrap.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/exit/exit_port.dart';
import 'package:ssb_runner/platform/restart/restart_app.dart';
import 'package:ssb_runner/platform/share/web_challenge_query.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/platform/window/window_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_app/exit_flow.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';

/// Everything `MainApp` wires together at startup.
///
/// Every field defaults to the production implementation, so callers that do
/// not pass a bundle get exactly the previous behaviour. Tests pass a bundle
/// of fakes instead of reaching into singleton state
/// (docs/design/test_coverage_95_design.md §3, Seam #2).
@immutable
class MainAppBootstrap {
  const new({
    this.createDatabase = _createDatabase,
    this.createAudioLoader = _createAudioLoader,
    this.createAudioPlayer = _createAudioPlayer,
    this.createCallsignLoader = _createCallsignLoader,
    this.createDxccManager = _createDxccManager,
    this.createGeometry = _createGeometry,
    this.bootstrapLogging = _bootstrapLogging,
    this.flushLogs = _flushLogs,
    this.ensureDatabaseReady = _ensureDatabaseReady,
    this.verifyDatabaseHealth = _verifyDatabaseHealth,
    this.initAudio = _initAudio,
    this.deinitAudio = _deinitAudio,
    this.startsAudioDuringBoot = _startsAudioDuringBoot,
    this.revealWindow = _revealWindow,
    this.installExitHooks = installPlatformExitHooks,
    this.requestAppExit = requestAppExitWithBootstrap,
    this.scheduleTestWindowClose = _scheduleTestWindowClose,
    this.startAudioMonitor = _startAudioMonitor,
    this.stopAudioMonitor = _stopAudioMonitor,
    this.disposeAudioMonitor = _disposeAudioMonitor,
    this.restartApplication = _restartApplication,
    this.loadFonts = _loadFonts,
    this.areFontsLoaded = _areFontsLoaded,
    this.initComputePool = _initComputePool,
    this.disposeComputePool = _disposeComputePool,
    this.prefetchDeferredUi,
    this.takeWebChallengeQuery = _takeWebChallengeQuery,
    this.databaseHealthTimeout = const Duration(seconds: 10),
  });

  /// Builds the single database instance shared by the providers, the startup
  /// health probe and the history backup entry.
  final AppDatabase Function() createDatabase;

  final AudioLoader Function() createAudioLoader;

  final AudioPlayer Function() createAudioPlayer;

  final CallsignLoader Function() createCallsignLoader;

  final DxccManager Function(AppDatabase database) createDxccManager;

  final WindowGeometryController Function() createGeometry;

  final Future<void> Function() bootstrapLogging;

  final Future<void> Function() flushLogs;

  final Future<DatabaseBootstrap> Function() ensureDatabaseReady;

  final Future<DatabaseHealth> Function(AppDatabase database)
  verifyDatabaseHealth;

  final Future<bool> Function() initAudio;

  final Future<void> Function() deinitAudio;

  /// Whether the engine starts during boot instead of on the first gesture.
  final bool Function() startsAudioDuringBoot;

  final Future<void> Function() revealWindow;

  final void Function({required AsyncAction onPageHide}) installExitHooks;

  final Future<AppExitResponse> Function(
    MainAppBootstrap bootstrap,
    AudioInitTracker audio,
  )
  requestAppExit;

  final void Function() scheduleTestWindowClose;

  final void Function() startAudioMonitor;

  final void Function() stopAudioMonitor;

  final void Function() disposeAudioMonitor;

  final Future<void> Function() restartApplication;

  final Future<void> Function(Locale locale) loadFonts;

  /// Whether the font subset required by a given locale is already available.
  final bool Function(Locale locale) areFontsLoaded;

  final Future<void> Function() initComputePool;

  final Future<void> Function() disposeComputePool;

  /// Loads the deferred settings and keyboard-reference parts during idle
  /// time. Null falls back to the production prefetch in `MainApp`, so this
  /// bundle never has to import the UI launchers.
  final Future<void> Function(AppSettings? settings)? prefetchDeferredUi;

  /// Consumes `?challenge=` from the browser URL (returns absent on native).
  final WebChallengeQuery Function() takeWebChallengeQuery;

  /// Bound on the startup database health probe before failing as timed out.
  final Duration databaseHealthTimeout;
}

/// Answers the platform's exit request using [bootstrap]'s wiring.
Future<AppExitResponse> requestAppExitWithBootstrap(
  MainAppBootstrap bootstrap,
  AudioInitTracker audio,
) {
  return handlePlatformExitRequest(
    audio: audio,
    stopAudioMonitor: () async {
      bootstrap.stopAudioMonitor();
    },
    deinitAudio: bootstrap.deinitAudio,
    disposeWorkers: bootstrap.disposeComputePool,
    flushLogs: bootstrap.flushLogs,
    onError: (step, error, stackTrace) => log.warn(
      '$step failed',
      tag: 'exit',
      error: error,
      stackTrace: stackTrace,
    ),
  );
}

AppDatabase _createDatabase() => AppDatabase();

AudioLoader _createAudioLoader() => AudioLoader();

AudioPlayer _createAudioPlayer() => AudioPlayer(
  noiseBedPrewarmer: noiseBedPrewarmer,
  // Share the prewarmer's renderer so the whole page keeps exactly one
  // long-lived noise bed worker.
  noiseBedRenderer: noiseBedPrewarmer.renderer,
);

CallsignLoader _createCallsignLoader() => CallsignLoader();

DxccManager _createDxccManager(AppDatabase database) =>
    DxccManager(database: database);

WindowGeometryController _createGeometry() => WindowGeometryController();

Future<void> _bootstrapLogging() => bootstrapLoggingAfterFirstFrame();

Future<void> _flushLogs() => flushLogs();

Future<DatabaseBootstrap> _ensureDatabaseReady() => ensureDatabaseReady();

Future<DatabaseHealth> _verifyDatabaseHealth(AppDatabase database) =>
    verifyDatabaseHealth(database);

Future<bool> _initAudio() => ensureAudioInitialized();

Future<void> _deinitAudio() => deinitializeAudioForExit();

bool _startsAudioDuringBoot() => initializesAudioAtStartup;

Future<void> _revealWindow() => revealWindow();

void _scheduleTestWindowClose() => scheduleTestWindowClose();

void _startAudioMonitor() => startAudioMonitor();

void _stopAudioMonitor() => stopAudioMonitor();

void _disposeAudioMonitor() => disposeAudioMonitor();

Future<void> _restartApplication() => restartApplication();

Future<void> _loadFonts(Locale locale) => loadAppFontsForLocale(locale);

bool _areFontsLoaded(Locale locale) => areAppFontsLoadedForLocale(locale);

Future<void> _initComputePool() => computePool.init(maxWorkers: 4);

Future<void> _disposeComputePool() => computePool.dispose();

WebChallengeQuery _takeWebChallengeQuery() => takeWebChallengeQuery();
