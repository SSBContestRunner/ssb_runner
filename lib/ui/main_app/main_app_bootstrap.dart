import 'dart:async';
import 'dart:ui' show AppExitResponse, Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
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
import 'package:ssb_runner/platform/audio/voice_pack.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/exit/exit_port.dart';
import 'package:ssb_runner/platform/restart/restart_app.dart';
import 'package:ssb_runner/platform/share/web_challenge_query.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/platform/window/window_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_app/exit_flow.dart';
import 'package:ssb_runner/ui/main_page/key_reference_launcher.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';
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
    this.prefetchDeferredUi = prefetchDeferredUiForSettings,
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

  /// Loads the deferred settings and keyboard-reference parts during idle time.
  final Future<void> Function(AppSettings? settings) prefetchDeferredUi;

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

/// Loads the deferred settings and keyboard-reference parts during idle time.
///
/// They are only needed after a user action, but fetching them once the app is
/// interactive removes the first-open delay without delaying the first frame.
Future<void> prefetchDeferredUiForSettings(AppSettings? settings) {
  return SchedulerBinding.instance.scheduleTask(
    () {
      unawaited(prefetchSettingsSheet());
      unawaited(prefetchKeyReferenceDialog());
      // Web production: pull the neutral/common voice packs during idle time
      // so a later RUN starts with zero network RTT.
      unawaited(voicePackRepository.prefetch());
      if (settings != null) {
        _warmUpVoices(settings);
        unawaited(_warmNoiseBedForNextRun(settings));
      }
    },
    Priority.idle,
    debugLabel: 'deferred-ui-prefetch',
  );
}

/// Two-stage silent warm-up (design §2.3.2): the pinned/default accent first,
/// then the remaining voices at low concurrency. Neither stage shows the
/// loading chip, so the standby screen stays quiet.
void _warmUpVoices(AppSettings settings) {
  final defaultAccent = settings.incomingAccent.assetDir ?? 'US';
  final remainingAccents = <String>[
    for (final accent in const <String>['US', 'UK', 'JP', 'IN', 'RU'])
      if (accent != defaultAccent) accent,
  ];
  unawaited(
    AudioLoader()
        .warmUp(
          accentDirs: <String>['Global', defaultAccent],
          phonicType: settings.phonicType,
          stage: 'idle_primary',
          reportProgress: false,
        )
        .then((_) {
          return AudioLoader().warmUp(
            accentDirs: remainingAccents,
            phonicType: settings.phonicType,
            stage: 'idle_secondary',
            reportProgress: false,
            concurrency: 2,
          );
        }),
  );
}

/// Renders the next run's receiver floor during the idle standby window.
///
/// Seed rules mirror `ContestManager.startContest`: an armed replay and a
/// one-shot/locked seed are known ahead of time, otherwise a fresh random
/// candidate is prepared and claimed by the next ordinary run.
Future<void> _warmNoiseBedForNextRun(AppSettings settings) {
  final replay = settings.pendingReplay;
  final difficulty = replay != null && replay.hasKnownDifficulty
      ? TrainingDifficulty.fromId(replay.difficultyId)
      : settings.difficulty;

  final int? audioSeed;
  if (replay != null && replay.hasKnownDifficulty) {
    audioSeed = replay.audioSeed;
  } else if (settings.pendingAudioSeed != null) {
    audioSeed = settings.pendingAudioSeed;
  } else if (settings.lockAudioSeed) {
    audioSeed = settings.audioSeed ?? settings.questionSeed;
  } else {
    audioSeed = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  }
  if (audioSeed == null) {
    return Future<void>.value();
  }
  return noiseBedPrewarmer.prepare(
    difficulty: difficulty,
    audioSeed: audioSeed,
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
