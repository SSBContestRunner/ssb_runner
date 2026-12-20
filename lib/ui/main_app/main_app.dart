import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';
import 'package:ssb_runner/ui/main_app/app_preferences_providers.dart';
import 'package:ssb_runner/ui/main_app/main_app_lifecycle.dart';
import 'package:ssb_runner/ui/main_app/main_app_shell.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';

/// Root widget: installs the platform hooks and renders the boot state.
class MainApp extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> with WidgetsBindingObserver {
  /// Cached on first use: Riverpod forbids touching `ref` from `dispose`.
  late final MainAppLifecycle _lifecycle = MainAppLifecycle(
    ref: ref,
    bootstrap: ref.read(appBootstrapProvider),
  );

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
    _lifecycle.attach();
  }

  /// Applies a language only after its font subset is ready.
  ///
  /// When the fonts are already loaded the switch happens synchronously in
  /// the same frame. Otherwise the locale is held back until the download
  /// completes, and a generation counter guards against a stale completion
  /// from an earlier switch.
  void _applyLanguage(AppLanguage target) {
    final resolved = _lifecycle.resolveLocaleFor(target);
    final generation = ++_localeSwitchGeneration;
    if (_lifecycle.areFontsLoaded(resolved)) {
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
    await _lifecycle.loadFonts(resolved);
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
    final resolved = _lifecycle.resolvePlatformLocales(locales);
    if (_lifecycle.areFontsLoaded(resolved)) {
      return;
    }
    final generation = ++_localeSwitchGeneration;
    unawaited(
      _loadFontsAndApplyLanguage(AppLanguage.auto, resolved, generation),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appBootProvider, (previous, next) {
      _lifecycle.handleBootState(next);
      if (next is AppBootReady) {
        _applyLanguage(ref.read(appLanguageProvider));
      }
    });
    ref.listen(appLanguageProvider, (previous, next) {
      if (previous != next) {
        _applyLanguage(next);
      }
    });

    return MainAppShell(
      bootstrap: _lifecycle.bootstrap,
      appliedLanguage: _appliedLanguage,
      home: _BootStateView(onHandover: _lifecycle.handOverInstance),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.detach();
    super.dispose();
  }
}

class _BootStateView extends ConsumerWidget {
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
          body: MainPage(
            startup: (firstLaunchPrompt: true, reviewMigration: true),
            onHandover: onHandover,
          ),
        );
      case AppBootFailed(:final message, :final retryable, :final storage):
        return _StartupFailure(
          message: message,
          retryable: retryable,
          storage: storage,
          onRetry: ref
              .read(appBootstrapProvider)
              .host
              .process
              .restartApplication,
        );
    }
  }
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

/// Maps a [BootTrace.stage] key to the label shown while the app boots.
String _bootStageLabel(AppLocalizations l10n, String? stage) {
  return switch (stage) {
    'prefs_ready' => l10n.startupLoadingSettings,
    'worker_manager_init' => l10n.startupPreparingWorkers,
    'db_ready' || 'db_health' => l10n.startupOpeningStorage,
    'dxcc_loaded' => l10n.startupLoadingRules,
    'callsign_loaded' => l10n.startupLoadingCallsigns,
    'soloud_init' => l10n.startupStartingAudio,
    _ => l10n.startupPreparing,
  };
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
