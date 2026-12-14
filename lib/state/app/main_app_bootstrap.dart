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
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/platform/exit/exit_port.dart';
import 'package:ssb_runner/platform/restart/restart_app.dart';
import 'package:ssb_runner/platform/share/web_challenge_query.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/platform/window/window_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Everything `MainApp` wires together at startup.
///
/// Every field defaults to the production implementation, so callers that do
/// not pass a bundle get exactly the previous behaviour. Tests pass a bundle
/// of fakes instead of reaching into singleton state
/// (docs/design/test_coverage_95_design.md §3, Seam #2).
///
/// The bundle is grouped by responsibility because the strict quality gates
/// cap every constructor at four parameters
/// (docs/design/quality_gates_strict.md §3).
@immutable
class MainAppBootstrap {
  const new({
    this.runtime = const AppRuntimeBootstrap(),
    this.media = const AppMediaBootstrap(),
    this.host = const AppHostBootstrap(),
    this.ui,
  });

  /// Storage, logging and catalogue loading.
  final AppRuntimeBootstrap runtime;

  /// Audio engine and the resident audio monitor.
  final AppMediaBootstrap media;

  /// Window, exit and process services.
  final AppHostBootstrap host;

  /// UI-only boot hooks; null falls back to the production implementations in
  /// `lib/ui/`, which this layer must not import.
  final UiBootHooks? ui;
}

/// Storage, logging and catalogue loading.
@immutable
class AppRuntimeBootstrap {
  const new({
    this.storage = const AppStorageBootstrap(),
    this.logging = const AppLoggingBootstrap(),
    this.catalog = const AppCatalogBootstrap(),
  });

  final AppStorageBootstrap storage;
  final AppLoggingBootstrap logging;
  final AppCatalogBootstrap catalog;
}

/// The database instance and its startup probes.
@immutable
class AppStorageBootstrap {
  const new({
    this.createDatabase = _createDatabase,
    this.ensureDatabaseReady = _ensureDatabaseReady,
    this.verifyDatabaseHealth = _verifyDatabaseHealth,
  });

  /// Builds the single database instance shared by the providers, the startup
  /// health probe and the history backup entry.
  final AppDatabase Function() createDatabase;

  final Future<DatabaseBootstrap> Function() ensureDatabaseReady;

  final Future<DatabaseHealth> Function(AppDatabase database)
  verifyDatabaseHealth;
}

/// Logging bootstrap and flush.
@immutable
class AppLoggingBootstrap {
  const new({
    this.bootstrapLogging = _bootstrapLogging,
    this.flushLogs = _flushLogs,
  });

  final AsyncAction bootstrapLogging;
  final AsyncAction flushLogs;
}

/// Callsign and DXCC catalogues loaded during boot.
@immutable
class AppCatalogBootstrap {
  const new({
    this.createCallsignLoader = _createCallsignLoader,
    this.createDxccManager = _createDxccManager,
    this.databaseHealthTimeout = const Duration(seconds: 10),
  });

  final CallsignLoader Function() createCallsignLoader;

  final DxccManager Function(AppDatabase database) createDxccManager;

  /// Bound on the startup database health probe before failing as timed out.
  final Duration databaseHealthTimeout;
}

/// Audio engine, monitor and exit deinit.
@immutable
class AppMediaBootstrap {
  const new({
    this.engine = const AppAudioBootstrap(),
    this.monitor = const AppAudioMonitorBootstrap(),
  });

  final AppAudioBootstrap engine;
  final AppAudioMonitorBootstrap monitor;
}

/// The audio engine lifecycle.
@immutable
class AppAudioBootstrap {
  const new({
    this.createAudioLoader = _createAudioLoader,
    this.createAudioPlayer = _createAudioPlayer,
    this.initAudio = _initAudio,
    this.deinitAudio = _deinitAudio,
  });

  final AudioLoader Function() createAudioLoader;
  final AudioPlayer Function() createAudioPlayer;
  final Future<bool> Function() initAudio;
  final AsyncAction deinitAudio;
}

/// The resident output monitor and whether boot starts the engine.
@immutable
class AppAudioMonitorBootstrap {
  const new({
    this.startsAudioDuringBoot = _startsAudioDuringBoot,
    this.startAudioMonitor = _startAudioMonitor,
    this.stopAudioMonitor = _stopAudioMonitor,
    this.disposeAudioMonitor = _disposeAudioMonitor,
  });

  /// Whether the engine starts during boot instead of on the first gesture.
  final bool Function() startsAudioDuringBoot;

  final void Function() startAudioMonitor;
  final void Function() stopAudioMonitor;
  final void Function() disposeAudioMonitor;
}

/// Window, exit and process services.
@immutable
class AppHostBootstrap {
  const new({
    this.window = const AppWindowBootstrap(),
    this.exit = const AppExitBootstrap(),
    this.process = const AppProcessBootstrap(),
  });

  final AppWindowBootstrap window;
  final AppExitBootstrap exit;
  final AppProcessBootstrap process;
}

/// Window geometry, reveal and the test window-close hook.
@immutable
class AppWindowBootstrap {
  const new({
    this.createGeometry = _createGeometry,
    this.revealWindow = _revealWindow,
    this.scheduleTestWindowClose = _scheduleTestWindowClose,
  });

  final WindowGeometryController Function() createGeometry;
  final AsyncAction revealWindow;
  final void Function() scheduleTestWindowClose;
}

/// Exit hooks and the platform exit request.
@immutable
class AppExitBootstrap {
  const new({
    this.installExitHooks = installPlatformExitHooks,
    this.requestAppExit = requestAppExitWithBootstrap,
  });

  final void Function({required AsyncAction onPageHide}) installExitHooks;

  final Future<AppExitResponse> Function(
    MainAppBootstrap bootstrap,
    AudioInitTracker audio,
  )
  requestAppExit;
}

/// Process-level services: restart, compute workers and the web challenge
/// query consumed on the first run.
@immutable
class AppProcessBootstrap {
  const new({
    this.restartApplication = _restartApplication,
    this.initComputePool = _initComputePool,
    this.disposeComputePool = _disposeComputePool,
    this.takeWebChallengeQuery = _takeWebChallengeQuery,
  });

  final AsyncAction restartApplication;
  final AsyncAction initComputePool;
  final AsyncAction disposeComputePool;
  final WebChallengeQuery Function() takeWebChallengeQuery;
}

/// The two hooks that need `lib/ui/`: font loading and the deferred settings /
/// keyboard-reference prefetch.
@immutable
class UiBootHooks {
  const new({required this.loadFonts, this.prefetchDeferredUi});

  final Future<void> Function(Locale locale) loadFonts;

  /// Loads the deferred settings and keyboard-reference parts during idle
  /// time.
  final Future<void> Function(AppSettings? settings)? prefetchDeferredUi;
}

/// Answers the platform's exit request using [bootstrap]'s wiring.
Future<AppExitResponse> requestAppExitWithBootstrap(
  MainAppBootstrap bootstrap,
  AudioInitTracker audio,
) {
  return handlePlatformExitRequest(
    audio: audio,
    stopAudioMonitor: () async {
      bootstrap.media.monitor.stopAudioMonitor();
    },
    deinitAudio: bootstrap.media.engine.deinitAudio,
    disposeWorkers: bootstrap.host.process.disposeComputePool,
    flushLogs: bootstrap.runtime.logging.flushLogs,
    onError: (step, error, stackTrace) => log.warn(
      '$step failed',
      tag: 'exit',
      error: CaughtError(error, stackTrace),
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

Future<void> _initComputePool() => computePool.init(maxWorkers: 4);

Future<void> _disposeComputePool() => computePool.dispose();

WebChallengeQuery _takeWebChallengeQuery() => takeWebChallengeQuery();
