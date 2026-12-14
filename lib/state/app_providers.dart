import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_app/main_app_bootstrap.dart';

/// Startup wiring; the default bundle is the production implementation.
///
/// `MainApp` overrides this provider with the bundle it was given, so tests keep
/// injecting fakes without touching singleton state.
final appBootstrapProvider = Provider<MainAppBootstrap>(
  (ref) => const MainAppBootstrap(),
);

/// One database instance for the whole app: the provider, the startup health
/// probe and the history backup entry all share it.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = ref.watch(appBootstrapProvider).createDatabase();
  ref.onDispose(() => unawaited(database.close()));
  return database;
});

final audioLoaderProvider = Provider<AudioLoader>(
  (ref) => ref.watch(appBootstrapProvider).createAudioLoader(),
);

final audioPlayerProvider = Provider<AudioPlayer>(
  (ref) => ref.watch(appBootstrapProvider).createAudioPlayer(),
);

final callsignLoaderProvider = Provider<CallsignLoader>(
  (ref) => ref.watch(appBootstrapProvider).createCallsignLoader(),
);

final dxccManagerProvider = Provider<DxccManager>(
  (ref) => ref
      .watch(appBootstrapProvider)
      .createDxccManager(ref.watch(appDatabaseProvider)),
);

/// Restores the saved window size after prefs load and records later resizes.
final windowGeometryProvider = Provider<WindowGeometryController>((ref) {
  final geometry = ref.watch(appBootstrapProvider).createGeometry();
  ref.onDispose(geometry.dispose);
  return geometry;
});

/// Tracks the audio initialisation so the exit path knows whether it is safe to
/// answer the platform's exit request.
final audioInitTrackerProvider = Provider<AudioInitTracker>(
  (ref) => AudioInitTracker(),
);

/// Set once the platform asked the app to exit; the boot sequence reads it
/// between steps instead of racing the exit path.
final appExitSignalProvider = Provider<MainAppExitSignal>(
  (ref) => MainAppExitSignal(),
);

/// The resident audio output monitor is provided by the desktop-only
/// `audio_monitor_providers.dart` so this file stays free of `dart:io` types.

/// Publishes the state a waiting browser tab reads before offering a takeover.
final singleInstanceStateTrackerProvider = Provider<SingleInstanceStateTracker>(
  (ref) {
    final tracker = SingleInstanceStateTracker(publish: setSingleInstanceState);
    ref.onDispose(tracker.dispose);
    return tracker;
  },
);

/// Dependencies the ready state hands to the main page.
class AppBootDeps {
  const new({required this.settings, this.warning});

  final AppSettings settings;

  /// Non-fatal problem to surface once the main page is up.
  final String? warning;
}

/// Startup states of [appBootProvider].
sealed class AppBootState {
  const new();
}

class AppBootLoading extends AppBootState {
  const new();
}

class AppBootReady extends AppBootState {
  const new(this.deps);

  final AppBootDeps deps;
}

class AppBootFailed extends AppBootState {
  const new(this.message, {this.retryable = false, this.storage = false});

  final String message;

  /// Whether the page offers a reload. Only web storage failures do.
  final bool retryable;

  /// Whether the failure is about history storage, so the page can explain it
  /// instead of showing a raw driver error.
  final bool storage;
}

/// Set once the platform asked the app to exit.
class MainAppExitSignal {
  bool requested = false;
}

/// Startup sequence that used to live in `main()`.
///
/// The initial state is always `AppBootLoading` and `build` performs no IO, so
/// the first frame only paints the splash. `MainApp` triggers `start` from its
/// first post-frame callback.
final appBootProvider = NotifierProvider<AppBootNotifier, AppBootState>(
  AppBootNotifier.new,
);

/// The settings instance once boot reached `AppBootReady`, or null before.
///
/// Root widgets such as `MainApp` must render the splash before settings
/// exist, so they depend on this nullable projection instead of the throwing
/// [appSettingsProvider].
final appSettingsOrNullProvider = Provider<AppSettings?>((ref) {
  final boot = ref.watch(appBootProvider);
  return boot is AppBootReady ? boot.deps.settings : null;
});

/// The settings instance, available only once boot reached `AppBootReady`.
///
/// Reading it earlier fails loudly instead of handing a half-initialised
/// facade to the UI.
final appSettingsProvider = Provider<AppSettings>((ref) {
  final settings = ref.watch(appSettingsOrNullProvider);
  if (settings != null) {
    return settings;
  }
  throw StateError(
    'appSettingsProvider was read before the application finished booting',
  );
});

class AppBootNotifier extends Notifier<AppBootState> {
  @override
  AppBootState build() => const AppBootLoading();

  Future<void> start() async {
    if (state is! AppBootLoading) {
      return;
    }

    final bootstrap = ref.read(appBootstrapProvider);
    await _bootstrapLogging(bootstrap);
    if (!ref.mounted) {
      return;
    }

    final warnings = <String>[];
    try {
      await _runStartup(bootstrap, warnings);
    } on Object catch (error, stackTrace) {
      log.fatal(
        'startup failed',
        tag: 'boot',
        error: error,
        stackTrace: stackTrace,
      );
      if (!ref.mounted) {
        return;
      }
      state = AppBootFailed('$error');
    }
  }

  Future<void> _bootstrapLogging(MainAppBootstrap bootstrap) async {
    try {
      await bootstrap.bootstrapLogging();
    } on Object catch (error, stackTrace) {
      // File logging is optional; the app must start without it. This record
      // still reaches the in-memory buffer.
      log.error(
        'logging bootstrap failed',
        tag: 'boot',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _runStartup(
    MainAppBootstrap bootstrap,
    List<String> warnings,
  ) async {
    if (_aborted) {
      return;
    }

    // Started first, awaited before the ready state: the engine takes
    // 80-165 ms and must be up before the first voice segment is played.
    final audioReady = _startAudio(bootstrap);

    final settings = await _loadSettings(bootstrap, warnings);
    if (settings == null || _aborted) {
      return;
    }

    await boot.step('worker_manager_init', bootstrap.initComputePool);
    if (_aborted) {
      return;
    }

    final dbOk = await _prepareDatabase(bootstrap, warnings);
    if (!dbOk || _aborted) {
      return;
    }

    await _loadLookups(warnings);
    if (_aborted) {
      return;
    }

    await audioReady;
    if (_aborted) {
      return;
    }

    // Stops the native startup heartbeat: everything below is runtime.
    boot.markReady();
    if (!ref.mounted) {
      return;
    }
    state = AppBootReady(
      AppBootDeps(
        settings: settings,
        warning: warnings.isEmpty ? null : warnings.join('\n'),
      ),
    );
    log.info('application ready', tag: 'boot');
  }

  Future<AppSettings?> _loadSettings(
    MainAppBootstrap bootstrap,
    List<String> warnings,
  ) async {
    final prefs = await boot.step(
      'prefs_ready',
      () => SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      ),
    );
    if (_aborted) {
      return null;
    }

    final settings = AppSettings(prefs: prefs);

    // The earliest point at which the saved window size can be known: the
    // prefs cache is loaded, so this adds no IO before the first frame.
    if (PlatformCapabilities.hasNativeWindow &&
        !ref.read(windowGeometryProvider).attach(settings)) {
      warnings.add(AppL10n.current.windowGeometryUnavailable);
    }

    // Apply the persisted verbosity choice as early as possible.
    log.setVerbose(settings.verboseLogging);

    // Hold the boot splash until the persisted language's font subset is
    // ready, so the first home frame never paints with missing glyphs.
    final explicitLocale = appLanguageLocale(settings.language);
    if (explicitLocale != null && !bootstrap.areFontsLoaded(explicitLocale)) {
      await bootstrap.loadFonts(explicitLocale);
      if (_aborted) {
        return null;
      }
    }
    return settings;
  }

  Future<bool> _prepareDatabase(
    MainAppBootstrap bootstrap,
    List<String> warnings,
  ) async {
    final database = ref.read(appDatabaseProvider);
    // Resolve the database folder before drift opens it: the result reports
    // whether the history could be carried over from older versions.
    final result = await boot.step('db_ready', bootstrap.ensureDatabaseReady);
    if (result.warning != null) {
      warnings.add(result.warning!);
    }

    // On the web a WASM failure must not silently continue with an in-memory
    // database: that would lose history on refresh. The probe makes the
    // failure explicit and the page offers a reload.
    final health = await boot.step(
      'db_health',
      () => _health(bootstrap, database),
    );
    if (!health.ok) {
      _logStorageFailure(health);
      if (!ref.mounted) {
        return false;
      }
      state = AppBootFailed(
        health.error!,
        retryable: PlatformCapabilities.isWeb,
        storage: true,
      );
      return false;
    }
    return true;
  }

  Future<void> _loadLookups(List<String> warnings) async {
    try {
      await boot.step('dxcc_loaded', ref.read(dxccManagerProvider).loadDxcc);
    } on Object catch (_) {
      // BootTrace logged the error already. Callsign lookups stay disabled
      // rather than keeping the whole app from starting.
      warnings.add('Callsign lookups are unavailable.');
    }
    if (_aborted) {
      return;
    }

    await boot.step(
      'callsign_loaded',
      ref.read(callsignLoaderProvider).loadCallsigns,
    );
  }

  bool get _aborted => ref.read(appExitSignalProvider).requested;

  Future<void> _startAudio(MainAppBootstrap bootstrap) {
    if (!bootstrap.startsAudioDuringBoot()) {
      return Future<void>.value();
    }
    return ref
        .read(audioInitTrackerProvider)
        .start(() => boot.step('soloud_init', bootstrap.initAudio));
  }

  Future<DatabaseHealth> _health(
    MainAppBootstrap bootstrap,
    AppDatabase database,
  ) {
    return bootstrap
        .verifyDatabaseHealth(database)
        .timeout(
          bootstrap.databaseHealthTimeout,
          onTimeout: () => const DatabaseHealth(
            error: 'database open timed out',
            persistent: false,
          ),
        );
  }

  void _logStorageFailure(DatabaseHealth health) {
    log.error(
      'database is not usable for history',
      tag: 'db',
      fields: <String, Object?>{
        'error': health.error,
        'implementation': health.implementation,
        'persistent': health.persistent,
      },
    );
  }
}
