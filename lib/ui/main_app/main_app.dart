import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:catcher_2/catcher_2.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/input/composition_flush.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';
import 'package:ssb_runner/ui/main_app/exit_flow.dart';
import 'package:ssb_runner/ui/main_app/home_page.dart';
import 'package:ssb_runner/ui/main_app/main_app_boot.dart';
import 'package:ssb_runner/ui/main_app/main_app_bootstrap.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

class MainApp extends StatefulWidget {
  const new({super.key, this.bootstrap = const MainAppBootstrap()});

  /// Startup wiring; the default bundle is the production implementation.
  final MainAppBootstrap bootstrap;

  @override
  State<StatefulWidget> createState() {
    return _MainAppState();
  }
}

class _MainAppState extends State<MainApp> with WidgetsBindingObserver {
  late final AppLifecycleListener _listener;

  /// One database instance for the whole app: the provider, the startup health
  /// probe and the history backup entry all share it.
  late final AppDatabase _database = widget.bootstrap.createDatabase();

  /// Toasts are only shown once the overlay exists.
  bool _uiReady = false;

  /// Owned here so the MaterialApp can rebuild when the language changes.
  final ValueNotifier<AppLanguage> _language = ValueNotifier(AppLanguage.auto);

  /// Owned here so the MaterialApp can rebuild when the theme changes.
  final ValueNotifier<ThemeMode> _themeMode = ValueNotifier(ThemeMode.light);

  /// Language actually handed to `MaterialApp.locale`. It only advances once
  /// the target locale's font subset is ready, so a switch never paints a
  /// frame with missing glyphs.
  AppLanguage _appliedLanguage = AppLanguage.auto;

  /// Monotonic generation used to drop stale font loads that finish after a
  /// newer language switch has already been requested.
  int _localeSwitchGeneration = 0;

  /// Restores the saved window size after prefs load and records later
  /// resizes. The window itself is configured in `revealWindow`.
  late final WindowGeometryController _geometry = widget.bootstrap
      .createGeometry();

  /// Tracks the audio initialisation so the exit path knows whether it is safe
  /// to answer the platform's exit request (see [_handleExitRequest]).
  final AudioInitTracker _audio = AudioInitTracker();

  /// Set by the exit path so the boot sequence stops dispatching new steps.
  final MainAppExitSignal _exitSignal = MainAppExitSignal();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listener = AppLifecycleListener(onExitRequested: _handleExitRequest);
    widget.bootstrap.installExitHooks(onPageHide: widget.bootstrap.deinitAudio);
    // The web engine drops the post-composition update, so the uppercase
    // formatter would never run for text an IME just committed.
    installWebCompositionFlush();

    storagePressureRevision.addListener(_showStoragePressureWarning);
    backupReminderRevision.addListener(_showBackupReminder);
    _language.addListener(_handleLanguageChanged);

    // The window is hidden until the first frame is on screen, so it appears
    // straight into the loading view instead of as a blank window.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      boot.markFirstFrame();
      _uiReady = true;
      unawaited(widget.bootstrap.revealWindow());
      log.info(
        'first frame visible',
        tag: 'boot',
        fields: <String, Object?>{
          'sinceProcessMs': boot.sinceProcessMs,
          'sinceMainMs': boot.elapsedMs,
        },
      );
    });

    widget.bootstrap.scheduleTestWindowClose();
  }

  Locale _resolveLocaleFor(AppLanguage language) {
    final explicit = appLanguageLocale(language);
    return resolveAppLocale(
      explicit == null
          ? WidgetsBinding.instance.platformDispatcher.locales
          : <Locale>[explicit],
      AppLocalizations.supportedLocales,
    );
  }

  /// Applies a language only after its font subset is ready.
  ///
  /// When the fonts are already loaded the switch happens synchronously in
  /// the same frame. Otherwise the locale is held back until the download
  /// completes, and a generation counter guards against a stale completion
  /// from an earlier switch.
  void _handleLanguageChanged() {
    _applyLanguage(_language.value);
  }

  void _applyLanguage(AppLanguage target) {
    final resolved = _resolveLocaleFor(target);
    final generation = ++_localeSwitchGeneration;
    if (widget.bootstrap.areFontsLoaded(resolved)) {
      if (_appliedLanguage != target) {
        setState(() => _appliedLanguage = target);
      }
      return;
    }
    unawaited(_loadFontsAndApplyLanguage(target, resolved, generation));
  }

  Future<void> _loadFontsAndApplyLanguage(
    AppLanguage target,
    Locale resolved,
    int generation,
  ) async {
    await widget.bootstrap.loadFonts(resolved);
    if (!mounted || generation != _localeSwitchGeneration) {
      return;
    }
    if (_appliedLanguage != target) {
      setState(() => _appliedLanguage = target);
    } else {
      setState(() {});
    }
  }

  /// Keeps `auto` following the platform locale once its fonts are ready.
  @override
  void didChangeLocales(List<Locale>? locales) {
    if (_language.value != AppLanguage.auto) {
      return;
    }
    final resolved = resolveAppLocale(
      locales ?? WidgetsBinding.instance.platformDispatcher.locales,
      AppLocalizations.supportedLocales,
    );
    if (widget.bootstrap.areFontsLoaded(resolved)) {
      return;
    }
    final generation = ++_localeSwitchGeneration;
    unawaited(
      _loadFontsAndApplyLanguage(AppLanguage.auto, resolved, generation),
    );
  }

  /// Last line of defence for "the window closed but the process stays".
  ///
  /// The bounded cleanup, the audio settle step and the force-exit fallback live
  /// in the desktop exit port; the browser only gets best-effort pagehide
  /// cleanup.
  Future<AppExitResponse> _handleExitRequest() {
    _exitSignal.requested = true;

    // A resize within the last 500ms may still be debounced.
    _geometry.flush();
    return widget.bootstrap.requestAppExit(widget.bootstrap, _audio);
  }

  /// Stops this page so another tab can take over the single instance.
  ///
  /// The coordinator in `web/index.html` only releases the Web Lock after this
  /// completes, so the database and the audio device are already closed when
  /// the other tab starts (docs/design/web_single_instance_design.md §4.2).
  Future<void> _handOverInstance() {
    _exitSignal.requested = true;
    // A resize within the last 500ms may still be debounced.
    _geometry.flush();
    return widget.bootstrap.requestAppExit(widget.bootstrap, _audio);
  }

  void _showStoragePressureWarning() {
    _showMaintenanceWarning(
      AppL10n.current.storageAlmostFull,
      AppL10n.current.storageBackupHint,
    );
  }

  void _showBackupReminder() {
    // The reminder is a web storage concern; desktop history is a normal file.
    if (!PlatformCapabilities.isWeb) {
      return;
    }
    _showMaintenanceWarning(
      AppL10n.current.historyBackupReminder,
      AppL10n.current.storageBackupHint,
    );
  }

  void _showMaintenanceWarning(String title, String? description) {
    if (!_uiReady) {
      return;
    }
    toastification.show(
      title: Text(title),
      description: description == null ? null : Text(description),
      autoCloseDuration: const Duration(seconds: 8),
      type: ToastificationType.warning,
      style: ToastificationStyle.fillColored,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      // The browser only allows audio to start inside a user gesture, so the
      // first click anywhere unlocks the engine instead of waiting for the run
      // button to do it.
      onPointerDown: (_) {
        if (!widget.bootstrap.startsAudioDuringBoot()) {
          unawaited(widget.bootstrap.initAudio());
        }
      },
      child: ToastificationWrapper(
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: _themeMode,
          builder: (context, themeMode, _) => MaterialApp(
            navigatorKey: Catcher2.navigatorKey,
            title: 'SSB Runner',
            locale: appLanguageLocale(_appliedLanguage),
            localeListResolutionCallback: resolveAppLocale,
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) {
              AppL10n.current = AppLocalizations.of(context);
              return child ?? const SizedBox.shrink();
            },
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: themeMode,
            home: _MainAppHome(
              database: _database,
              geometry: _geometry,
              audio: _audio,
              exitSignal: _exitSignal,
              language: _language,
              themeMode: _themeMode,
              bootstrap: widget.bootstrap,
              onHandover: _handOverInstance,
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.bootstrap.disposeAudioMonitor();
    _geometry.dispose();
    storagePressureRevision.removeListener(_showStoragePressureWarning);
    backupReminderRevision.removeListener(_showBackupReminder);
    _language.removeListener(_handleLanguageChanged);
    unawaited(_database.close());
    _listener.dispose();
    _language.dispose();
    _themeMode.dispose();
    super.dispose();
  }
}

class _MainAppHome extends StatelessWidget {
  const new({
    required this.database,
    required this.geometry,
    required this.audio,
    required this.exitSignal,
    required this.language,
    required this.themeMode,
    required this.bootstrap,
    required this.onHandover,
  });

  final AppDatabase database;
  final WindowGeometryController geometry;
  final AudioInitTracker audio;
  final MainAppExitSignal exitSignal;
  final ValueNotifier<AppLanguage> language;
  final ValueNotifier<ThemeMode> themeMode;
  final MainAppBootstrap bootstrap;

  /// Stops the page so another tab can take over the single instance.
  final AsyncAction onHandover;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AppDatabase>.value(value: database),
        RepositoryProvider(create: (context) => bootstrap.createAudioLoader()),
        RepositoryProvider(create: (context) => bootstrap.createAudioPlayer()),
        RepositoryProvider(
          create: (context) => bootstrap.createCallsignLoader(),
        ),
        RepositoryProvider(
          create: (context) => bootstrap.createDxccManager(context.read()),
        ),
      ],
      child: wrapWithAudioMonitor(
        BlocProvider(
          // No `load()` here: the first frame must only paint the splash.
          // `_BootGate` starts the IO after it.
          create: (context) => MainAppBootCubit(
            language: language,
            themeMode: themeMode,
            audio: audio,
            exitSignal: exitSignal,
            bootstrap: bootstrap,
          ),
          child: _BootGate(
            geometry: geometry,
            bootstrap: bootstrap,
            child: _BootStateView(
              onRetry: bootstrap.restartApplication,
              onHandover: onHandover,
            ),
          ),
        ),
      ),
    );
  }
}

class _BootStateView extends StatelessWidget {
  const new({required this.onRetry, required this.onHandover});

  final Future<void> Function() onRetry;

  /// Stops the page so another tab can take over the single instance.
  final AsyncAction onHandover;

  @override
  Widget build(BuildContext context) {
    return BlocListener<MainAppBootCubit, MainAppBootState>(
      listenWhen: (previous, current) =>
          current is MainAppBootReady && current.deps.warning != null,
      listener: (context, state) {
        if (state is! MainAppBootReady) {
          return;
        }
        final warning = state.deps.warning;
        if (warning == null) {
          return;
        }

        // The overlay may not be mounted yet when startup finishes before the
        // first frame.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _showStartupWarning(warning),
        );
      },
      child: BlocBuilder<MainAppBootCubit, MainAppBootState>(
        builder: (context, state) {
          switch (state) {
            case MainAppBootLoading():
              return const _BootSplash();
            case MainAppBootReady(:final deps):
              return HomePage(settings: deps.settings, onHandover: onHandover);
            case MainAppBootFailed(
              :final message,
              :final retryable,
              :final storage,
            ):
              return _StartupFailure(
                message: message,
                retryable: retryable,
                storage: storage,
                onRetry: onRetry,
              );
          }
        },
      ),
    );
  }
}

/// Starts the IO that used to run in `main()` once the first frame is on
/// screen.
///
/// Sits below `MultiRepositoryProvider` and inside `BlocProvider`, so it can
/// read the dependencies without touching them in `initState`.
class _BootGate extends StatefulWidget {
  const new({
    required this.geometry,
    required this.bootstrap,
    required this.child,
  });

  final WindowGeometryController geometry;
  final MainAppBootstrap bootstrap;
  final Widget child;

  @override
  State<_BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<_BootGate> {
  @override
  void initState() {
    super.initState();
    // Only register the callback here: `_MainAppState` registered its
    // reveal callback first, so the window is opaque before this runs.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  Future<void> _start() async {
    try {
      await widget.bootstrap.bootstrapLogging();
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

    if (!mounted) {
      return;
    }

    final cubit = context.read<MainAppBootCubit>();
    await cubit.load(
      database: context.read(),
      dxccManager: context.read(),
      callsignLoader: context.read(),
      // Desktop window controls do not exist in the browser.
      onSettingsReady: PlatformCapabilities.hasNativeWindow
          ? widget.geometry.attach
          : null,
    );

    if (cubit.state is MainAppBootFailed) {
      // The page keeps the Web Lock while the failure screen is up, so a
      // waiting tab sees why the instance is not handed over instead of
      // starting the same failing build next to it (design §4.3).
      setSingleInstanceState(SingleInstanceState.failed);
    }

    // Only a complete boot starts the monitor: a failed start or an abort by
    // the exit path leaves it off (design §4.1.1).
    final ready = cubit.state;
    if (!mounted || ready is! MainAppBootReady) {
      return;
    }
    widget.bootstrap.startAudioMonitor();
    _applyWebChallenge(ready.deps.settings);
    unawaited(widget.bootstrap.prefetchDeferredUi(ready.deps.settings));
  }

  /// Arms a challenge delivered through `?challenge=` on the web build.
  ///
  /// Native builds return absent; the query string is consumed (and removed)
  /// before the first run so a refresh cannot re-arm it.
  void _applyWebChallenge(AppSettings settings) {
    final query = widget.bootstrap.takeWebChallengeQuery();
    if (!query.present) {
      return;
    }
    final payload = query.payload;
    if (payload == null) {
      toastification.show(
        title: Text(AppL10n.current.shareWebChallengeFailed),
        autoCloseDuration: const Duration(seconds: 6),
        type: ToastificationType.warning,
        style: ToastificationStyle.fillColored,
      );
      return;
    }
    settings.armChallenge(PendingChallenge.fromPayload(payload));
    toastification.show(
      title: Text(AppL10n.current.shareWebChallengeLoaded),
      autoCloseDuration: const Duration(seconds: 6),
      type: ToastificationType.info,
      style: ToastificationStyle.fillColored,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Reports a non-fatal startup problem, such as the history not being where the
/// user expects it, without keeping the app from running.
void _showStartupWarning(String message) {
  toastification.show(
    title: Text(AppL10n.current.startupWarningTitle),
    description: Text(message),
    type: ToastificationType.warning,
    style: ToastificationStyle.fillColored,
    autoCloseDuration: const Duration(seconds: 10),
  );
}

/// Splash shown between the first frame and `application ready`.
///
/// The HTML loader hands off to this widget at `flutter-first-frame`; the stage
/// text comes from [BootTrace.stage], so a slow database or DXCC import is
/// visible instead of looking like a stuck spinner.
class _BootSplash extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = ColorScheme.of(context);
    return ColoredBox(
      color: colors.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/logo/logo_mark.png', width: 96, height: 96),
            const SizedBox(height: 28),
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 18),
            ValueListenableBuilder<String?>(
              valueListenable: boot.stage,
              builder: (context, stage, _) => Text(
                _bootStageLabel(l10n, stage),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _bootStageLabel(AppLocalizations l10n, String? stage) {
  switch (stage) {
    case 'prefs_ready':
      return l10n.startupLoadingSettings;
    case 'worker_manager_init':
      return l10n.startupPreparingWorkers;
    case 'db_ready':
    case 'db_health':
      return l10n.startupOpeningStorage;
    case 'dxcc_loaded':
      return l10n.startupLoadingRules;
    case 'callsign_loaded':
      return l10n.startupLoadingCallsigns;
    case 'soloud_init':
      return l10n.startupStartingAudio;
    default:
      return l10n.startupPreparing;
  }
}

class _StartupFailure extends StatelessWidget {
  const new({
    required this.message,
    required this.retryable,
    required this.storage,
    required this.onRetry,
  });

  final String message;
  final bool retryable;
  final bool storage;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 16),
              Text(l10n.startupFailedTitle),
              const SizedBox(height: 8),
              Text(
                storage ? l10n.startupStorageFailed : message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              SelectableText(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  if (retryable)
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh),
                      label: Text(l10n.retry),
                    ),
                  OutlinedButton(
                    onPressed: () => copyDiagnosticSummary(context),
                    child: Text(l10n.copyDiagnostics),
                  ),
                  FilledButton(
                    onPressed: () => exportDiagnosticArchive(context),
                    child: Text(l10n.exportLogs),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
