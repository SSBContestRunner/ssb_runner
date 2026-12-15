import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/app_boot_state.dart';
import 'package:ssb_runner/state/app/app_runtime_providers.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';

/// Set once the platform asked the app to exit; the boot sequence reads it
/// between steps instead of racing the exit path.
final appExitSignalProvider = Provider<MainAppExitSignal>(
  (ref) => MainAppExitSignal(),
);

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
/// `appSettingsProvider`.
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

  Future<void> start({UiBootHooks? uiHooks}) async {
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
      await _runStartup(bootstrap, warnings, uiHooks);
    } on Object catch (error, stackTrace) {
      log.fatal(
        'startup failed',
        tag: 'boot',
        error: CaughtError(error, stackTrace),
      );
      if (!ref.mounted) {
        return;
      }
      state = AppBootFailed('$error');
    }
  }

  Future<void> _bootstrapLogging(MainAppBootstrap bootstrap) async {
    try {
      await bootstrap.runtime.logging.bootstrapLogging();
    } on Object catch (error, stackTrace) {
      // File logging is optional; the app must start without it. This record
      // still reaches the in-memory buffer.
      log.error(
        'logging bootstrap failed',
        tag: 'boot',
        error: CaughtError(error, stackTrace),
      );
    }
  }

  Future<void> _runStartup(
    MainAppBootstrap bootstrap,
    List<String> warnings,
    UiBootHooks? uiHooks,
  ) async {
    if (_aborted) {
      return;
    }

    // Started first, awaited before the ready state: the engine takes
    // 80-165 ms and must be up before the first voice segment is played.
    final audioReady = _startAudio(bootstrap);

    final settings = await _loadSettings(bootstrap, warnings, uiHooks);
    if (settings == null) {
      return;
    }

    final started = await _runBootSteps(bootstrap, warnings, audioReady);
    if (!started) {
      return;
    }

    _markReady(settings, warnings);
  }

  /// Runs the remaining boot steps and reports whether the sequence may
  /// continue to the ready state.
  Future<bool> _runBootSteps(
    MainAppBootstrap bootstrap,
    List<String> warnings,
    Future<void> audioReady,
  ) async {
    // The settings step can observe the exit signal, so the worker pool must
    // not start once the app is already leaving.
    if (_aborted) {
      return false;
    }

    await boot.step(
      'worker_manager_init',
      bootstrap.host.process.initComputePool,
    );
    if (_aborted) {
      return false;
    }

    final dbOk = await _prepareDatabase(bootstrap, warnings);
    if (!dbOk || _aborted) {
      return false;
    }

    await _loadLookups(warnings);
    if (_aborted) {
      return false;
    }

    await audioReady;
    return !_aborted;
  }

  /// Publishes the ready state once every boot step finished.
  void _markReady(AppSettings settings, List<String> warnings) {
    // Stops the native startup heartbeat: everything below is runtime.
    boot.markReady();
    if (!ref.mounted) {
      return;
    }
    state = AppBootReady(
      AppBootDeps(settings: settings, warning: _warningOf(warnings)),
    );
    log.info('application ready', tag: 'boot');
  }

  String? _warningOf(List<String> warnings) =>
      warnings.isEmpty ? null : warnings.join('\n');

  Future<AppSettings?> _loadSettings(
    MainAppBootstrap bootstrap,
    List<String> warnings,
    UiBootHooks? uiHooks,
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
    log.setVerbose(verbose: settings.verboseLogging);

    // Hold the boot splash until the persisted language's font subset is
    // ready, so the first home frame never paints with missing glyphs.
    final explicitLocale = appLanguageLocale(settings.language);
    final hooks = uiHooks ?? bootstrap.ui;
    if (explicitLocale != null &&
        hooks != null &&
        !(hooks.areFontsLoaded?.call(explicitLocale) ?? false)) {
      await hooks.loadFonts(explicitLocale);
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
    final result = await boot.step(
      'db_ready',
      bootstrap.runtime.storage.ensureDatabaseReady,
    );
    final warning = result.warning;
    if (warning != null) {
      warnings.add(warning);
    }

    // On the web a WASM failure must not silently continue with an in-memory
    // database: that would lose history on refresh. The probe makes the
    // failure explicit and the page offers a reload.
    final health = await boot.step(
      'db_health',
      () => bootstrap.runtime.storage
          .verifyDatabaseHealth(database)
          .timeout(
            bootstrap.runtime.catalog.databaseHealthTimeout,
            onTimeout: () => const DatabaseHealth(
              error: 'database open timed out',
              persistent: false,
            ),
          ),
    );
    if (health.ok) {
      return true;
    }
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
    if (!bootstrap.media.monitor.startsAudioDuringBoot()) {
      return Future<void>.value();
    }
    return ref
        .read(audioInitTrackerProvider)
        .start(
          () => boot.step('soloud_init', bootstrap.media.engine.initAudio),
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
