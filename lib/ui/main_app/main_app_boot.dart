import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_app/main_app_bootstrap.dart';

/// Dependencies the ready state hands to the main page.
@immutable
class MainAppBootDeps {
  const new({required this.settings, this.warning});

  final AppSettings settings;

  /// Non-fatal problem to surface once the main page is up.
  final String? warning;
}

/// Startup states of [MainAppBootCubit].
sealed class MainAppBootState {
  const new();
}

class MainAppBootLoading extends MainAppBootState {
  const new();
}

class MainAppBootReady extends MainAppBootState {
  const new(this.deps);

  final MainAppBootDeps deps;
}

class MainAppBootFailed extends MainAppBootState {
  const new(this.message, {this.retryable = false, this.storage = false});

  final String message;

  /// Whether the page offers a reload. Only web storage failures do.
  final bool retryable;

  /// Whether the failure is about history storage, so the page can explain it
  /// instead of showing a raw driver error.
  final bool storage;
}

/// Set once the platform asked the app to exit.
///
/// The boot sequence reads it between steps, so a close during startup stops
/// dispatching new work instead of racing the exit path.
class MainAppExitSignal {
  bool requested = false;
}

/// Runs the startup sequence that used to live in `main()`.
///
/// Extracted from `MainApp` so the state machine can be tested without a
/// widget tree or the real database
/// (docs/design/test_coverage_95_design.md §3, Seam #2).
class MainAppBootCubit extends Cubit<MainAppBootState> {
  new({
    required this._language,
    required this._themeMode,
    required this._audio,
    required this._exitSignal,
    this._bootstrap = const MainAppBootstrap(),
  }) : super(const MainAppBootLoading());

  final ValueNotifier<AppLanguage> _language;
  final ValueNotifier<ThemeMode> _themeMode;

  /// Shared with `_MainAppState` so the exit path can tell whether the audio
  /// initialisation already settled.
  final AudioInitTracker _audio;

  /// Shared with `_MainAppState` so a close during startup stops the sequence.
  final MainAppExitSignal _exitSignal;

  final MainAppBootstrap _bootstrap;

  Future<void> load({
    required AppDatabase database,
    required DxccManager dxccManager,
    required CallsignLoader callsignLoader,
    bool Function(AppSettings settings)? onSettingsReady,
  }) async {
    final warnings = <String>[];

    try {
      if (_aborted()) {
        return;
      }

      // Started first, awaited before the ready state: the engine takes
      // 80-165 ms and must be up before the first voice segment is played. The
      // tracker wraps this call in place so the exit path can wait for a
      // settled engine; the browser only allows audio after a user gesture and
      // starts on click.
      final audioReady = _startAudio();

      final settings = await _loadSettings(
        warnings: warnings,
        onSettingsReady: onSettingsReady,
      );
      if (settings == null || _aborted()) {
        return;
      }

      // Fixed warm pool (`computePool`): replaces `worker_manager` 7.2.9, whose
      // `dynamicSpawning: true` mode entered a microtask spin-loop deadlock
      // when concurrent warm-up and pile-up decodes saturated initializing
      // workers, and whose `numberOfProcessors - 1` formula yielded 0 workers
      // on single-core VMs. The fixed pool is disposed in the exit path.
      await boot.step('worker_manager_init', _bootstrap.initComputePool);
      if (_aborted()) {
        return;
      }

      final dbOk = await _prepareDatabase(database, warnings);
      if (!dbOk || _aborted()) {
        return;
      }

      await _loadLookups(
        dxccManager: dxccManager,
        callsignLoader: callsignLoader,
        warnings: warnings,
      );
      if (_aborted()) {
        return;
      }

      await audioReady;
      if (_aborted()) {
        return;
      }

      // Stops the native startup heartbeat: everything below is runtime.
      boot.markReady();
      emit(
        MainAppBootReady(
          MainAppBootDeps(
            settings: settings,
            warning: warnings.isEmpty ? null : warnings.join('\n'),
          ),
        ),
      );
      log.info('application ready', tag: 'boot');
    } on Object catch (error, stackTrace) {
      log.fatal(
        'startup failed',
        tag: 'boot',
        error: error,
        stackTrace: stackTrace,
      );
      emit(MainAppBootFailed('$error'));
    }
  }

  Future<AppSettings?> _loadSettings({
    required List<String> warnings,
    bool Function(AppSettings settings)? onSettingsReady,
  }) async {
    final prefs = await boot.step(
      'prefs_ready',
      () => SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      ),
    );
    if (_aborted()) {
      return null;
    }

    final settings = AppSettings(
      prefs: prefs,
      languageNotifier: _language,
      themeModeNotifier: _themeMode,
    );

    // The earliest point at which the saved window size can be known: the
    // prefs cache is loaded, so this adds no IO before the first frame.
    // Window geometry is optional; a system where the native window manager
    // cannot load keeps running without size restore and resize memory.
    if (onSettingsReady?.call(settings) == false) {
      warnings.add(AppL10n.current.windowGeometryUnavailable);
    }

    // Apply the persisted verbosity choice as early as possible.
    log.setVerbose(settings.verboseLogging);

    // Hold the boot splash until the persisted language's font subset is
    // ready, so the first home frame never paints with missing glyphs.
    final explicitLocale = appLanguageLocale(settings.language);
    if (explicitLocale != null && !_bootstrap.areFontsLoaded(explicitLocale)) {
      await _bootstrap.loadFonts(explicitLocale);
      if (_aborted()) {
        return null;
      }
    }
    return settings;
  }

  Future<bool> _prepareDatabase(
    AppDatabase database,
    List<String> warnings,
  ) async {
    // Resolve the database folder before drift opens it: the result reports
    // whether the history could be carried over from older versions.
    final bootstrap = await boot.step(
      'db_ready',
      _bootstrap.ensureDatabaseReady,
    );
    if (bootstrap.warning != null) {
      warnings.add(bootstrap.warning!);
    }

    // On the web a WASM failure must not silently continue with an in-memory
    // database: that would lose history on refresh. The probe makes the
    // failure explicit and the page offers a reload. A stuck worker becomes
    // the same retryable page instead of leaving the loading spinner up.
    final health = await boot.step('db_health', () => _health(database));
    if (!health.ok) {
      _logStorageFailure(health);
      emit(
        MainAppBootFailed(
          health.error!,
          retryable: PlatformCapabilities.isWeb,
          storage: true,
        ),
      );
      return false;
    }
    return true;
  }

  Future<void> _loadLookups({
    required DxccManager dxccManager,
    required CallsignLoader callsignLoader,
    required List<String> warnings,
  }) async {
    try {
      await boot.step('dxcc_loaded', dxccManager.loadDxcc);
    } on Object catch (_) {
      // BootTrace logged the error already. Callsign lookups stay disabled
      // rather than keeping the whole app from starting.
      warnings.add('Callsign lookups are unavailable.');
    }
    if (_aborted()) {
      return;
    }

    await boot.step('callsign_loaded', callsignLoader.loadCallsigns);
  }

  bool _aborted() => _exitSignal.requested;

  Future<void> _startAudio() {
    if (!_bootstrap.startsAudioDuringBoot()) {
      return Future<void>.value();
    }
    return _audio.start(() => boot.step('soloud_init', _bootstrap.initAudio));
  }

  Future<DatabaseHealth> _health(AppDatabase database) {
    return _bootstrap
        .verifyDatabaseHealth(database)
        .timeout(
          _bootstrap.databaseHealthTimeout,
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
