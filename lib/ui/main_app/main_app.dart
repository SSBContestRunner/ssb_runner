import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:catcher_2/catcher_2.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/input/composition_flush.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_preferences_providers.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';
import 'package:ssb_runner/ui/main_app/deferred_ui_prefetch.dart';
import 'package:ssb_runner/ui/main_app/exit_flow.dart';
import 'package:ssb_runner/ui/main_app/main_app_bootstrap.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

class MainApp extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> with WidgetsBindingObserver {
  late final AppLifecycleListener _listener;

  /// Cached in `initState`: Riverpod forbids touching `ref` from `dispose`.
  late final MainAppBootstrap _bootstrap = ref.read(appBootstrapProvider);

  /// Toasts are only shown once the overlay exists.
  bool _uiReady = false;

  /// Language actually handed to `MaterialApp.locale`. It only advances once
  /// the target locale's font subset is ready, so a switch never paints a
  /// frame with missing glyphs.
  AppLanguage _appliedLanguage = AppLanguage.auto;

  /// Monotonic generation used to drop stale font loads that finish after a
  /// newer language switch has already been requested.
  int _localeSwitchGeneration = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listener = AppLifecycleListener(onExitRequested: _handleExitRequest);
    final bootstrap = _bootstrap;
    bootstrap.installExitHooks(onPageHide: bootstrap.deinitAudio);
    // The web engine drops the post-composition update, so the uppercase
    // formatter would never run for text an IME just committed.
    installWebCompositionFlush();

    storagePressureRevision.addListener(_showStoragePressureWarning);
    backupReminderRevision.addListener(_showBackupReminder);

    // The window is hidden until the first frame is on screen, so it appears
    // straight into the loading view instead of as a blank window.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      boot.markFirstFrame();
      _uiReady = true;
      unawaited(bootstrap.revealWindow());
      log.info(
        'first frame visible',
        tag: 'boot',
        fields: <String, Object?>{
          'sinceProcessMs': boot.sinceProcessMs,
          'sinceMainMs': boot.elapsedMs,
        },
      );
      unawaited(ref.read(appBootProvider.notifier).start());
    });

    bootstrap.scheduleTestWindowClose();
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
  void _applyLanguage(AppLanguage target) {
    final resolved = _resolveLocaleFor(target);
    final generation = ++_localeSwitchGeneration;
    if (_bootstrap.areFontsLoaded(resolved)) {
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
    await _bootstrap.loadFonts(resolved);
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
    if (ref.read(appLanguageProvider) != AppLanguage.auto) {
      return;
    }
    final resolved = resolveAppLocale(
      locales ?? WidgetsBinding.instance.platformDispatcher.locales,
      AppLocalizations.supportedLocales,
    );
    if (_bootstrap.areFontsLoaded(resolved)) {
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
    ref.read(appExitSignalProvider).requested = true;

    // A resize within the last 500ms may still be debounced.
    ref.read(windowGeometryProvider).flush();
    final bootstrap = _bootstrap;
    return bootstrap.requestAppExit(
      bootstrap,
      ref.read(audioInitTrackerProvider),
    );
  }

  /// Stops this page so another tab can take over the single instance.
  ///
  /// The coordinator in `web/index.html` only releases the Web Lock after this
  /// completes, so the database and the audio device are already closed when
  /// the other tab starts (docs/design/web_single_instance_design.md §4.2).
  Future<void> _handOverInstance() {
    ref.read(appExitSignalProvider).requested = true;
    // A resize within the last 500ms may still be debounced.
    ref.read(windowGeometryProvider).flush();
    final bootstrap = _bootstrap;
    return bootstrap.requestAppExit(
      bootstrap,
      ref.read(audioInitTrackerProvider),
    );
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

  /// Reacts to a finished boot: starts the monitor, prefetches deferred UI,
  /// surfaces a non-fatal warning and arms a web challenge.
  void _handleBootState(AppBootState state) {
    if (state case AppBootFailed()) {
      // The page keeps the Web Lock while the failure screen is up, so a
      // waiting tab sees why the instance is not handed over instead of
      // starting the same failing build next to it (design §4.3).
      setSingleInstanceState(SingleInstanceState.failed);
      return;
    }
    if (state is! AppBootReady) {
      return;
    }

    final bootstrap = _bootstrap;
    bootstrap.startAudioMonitor();
    final settings = state.deps.settings;
    _applyWebChallenge(bootstrap, settings);
    final prefetch =
        bootstrap.prefetchDeferredUi ?? prefetchDeferredUiForSettings;
    unawaited(prefetch(settings));
    _applyLanguage(ref.read(appLanguageProvider));

    final warning = state.deps.warning;
    if (warning != null) {
      // The overlay may not be mounted yet when startup finishes before the
      // first frame.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showStartupWarning(warning),
      );
    }
  }

  /// Arms a challenge delivered through `?challenge=` on the web build.
  ///
  /// Native builds return absent; the query string is consumed (and removed)
  /// before the first run so a refresh cannot re-arm it.
  void _applyWebChallenge(MainAppBootstrap bootstrap, AppSettings settings) {
    final query = bootstrap.takeWebChallengeQuery();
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
  Widget build(BuildContext context) {
    ref.listen(appBootProvider, (previous, next) => _handleBootState(next));
    ref.listen(appLanguageProvider, (previous, next) {
      if (previous != next) {
        _applyLanguage(next);
      }
    });

    final themeMode = ref.watch(appThemeModeProvider);
    final bootstrap = _bootstrap;

    return Listener(
      behavior: HitTestBehavior.translucent,
      // The browser only allows audio to start inside a user gesture, so the
      // first click anywhere unlocks the engine instead of waiting for the run
      // button to do it.
      onPointerDown: (_) {
        if (!bootstrap.startsAudioDuringBoot()) {
          unawaited(bootstrap.initAudio());
        }
      },
      child: ToastificationWrapper(
        child: MaterialApp(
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
          home: _BootStateView(onHandover: _handOverInstance),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bootstrap.disposeAudioMonitor();
    storagePressureRevision.removeListener(_showStoragePressureWarning);
    backupReminderRevision.removeListener(_showBackupReminder);
    _listener.dispose();
    super.dispose();
  }
  const new({required this.onHandover});

  /// Stops the page so another tab can take over the single instance.
  final AsyncAction onHandover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appBootProvider);
    switch (state) {
      case AppBootLoading():
        return const _BootSplash();
      case AppBootReady():
        return Scaffold(
          body: MainPage(enableFirstLaunchPrompt: true, onHandover: onHandover),
        );
      case AppBootFailed(:final message, :final retryable, :final storage):
        return _StartupFailure(
          message: message,
          retryable: retryable,
          storage: storage,
          onRetry: ref.read(appBootstrapProvider).restartApplication,
        );
    }
  }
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
