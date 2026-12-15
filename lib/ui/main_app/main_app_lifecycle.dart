import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/db/history_maintenance.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/input/composition_flush.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/main_app/main_app_boot_reactions.dart';
import 'package:toastification/toastification.dart';

/// Platform hooks and one-shot warnings that live outside the widget tree.
///
/// The bootstrap is expected to be cached by the caller: Riverpod forbids
/// touching `ref` from `dispose`, so [detach] only touches captured state.
class MainAppLifecycle {
  new({required this.ref, required this.bootstrap});

  final WidgetRef ref;
  final MainAppBootstrap bootstrap;

  late final MainAppBootReactions _reactions = MainAppBootReactions(
    ref: ref,
    bootstrap: bootstrap,
  );

  late final AppLifecycleListener _listener;

  /// Toasts are only shown once the overlay exists.
  bool _uiReady = false;

  /// Installs the lifecycle hooks and schedules the first-frame hand-over.
  void attach() {
    _listener = AppLifecycleListener(onExitRequested: _handleExitRequest);
    bootstrap.host.exit.installExitHooks(
      onPageHide: bootstrap.media.engine.deinitAudio,
    );
    // The web engine drops the post-composition update, so the uppercase
    // formatter would never run for text an IME just committed.
    installWebCompositionFlush();

    storagePressureRevision.addListener(_showStoragePressureWarning);
    backupReminderRevision.addListener(_showBackupReminder);

    // The window is hidden until the first frame is on screen, so it appears
    // straight into the loading view instead of as a blank window.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onFirstFrame());

    bootstrap.host.window.scheduleTestWindowClose();
  }

  /// Releases the platform hooks installed by [attach].
  void detach() {
    bootstrap.media.monitor.disposeAudioMonitor();
    storagePressureRevision.removeListener(_showStoragePressureWarning);
    backupReminderRevision.removeListener(_showBackupReminder);
    _listener.dispose();
  }

  /// Reacts to a finished boot; see [MainAppBootReactions.handleBootState].
  void handleBootState(AppBootState state) => _reactions.handleBootState(state);

  /// Resolves the effective [Locale] for [language].
  Locale resolveLocaleFor(AppLanguage language) =>
      _reactions.resolveLocaleFor(language);

  /// Resolves a platform locale list against supported locales.
  Locale resolvePlatformLocales(List<Locale>? locales) =>
      _reactions.resolvePlatformLocales(locales);

  /// Whether the font subset for [resolved] is already loaded.
  bool areFontsLoaded(Locale resolved) => _reactions.areFontsLoaded(resolved);

  /// Loads the font subset for [resolved].
  Future<void> loadFonts(Locale resolved) => _reactions.loadFonts(resolved);

  /// Stops this page so another tab can take over the single instance.
  ///
  /// The coordinator in `web/index.html` only releases the Web Lock after this
  /// completes, so the database and the audio device are already closed when
  /// the other tab starts (docs/design/web_single_instance_design.md §4.2).
  Future<AppExitResponse> handOverInstance() {
    ref.read(appExitSignalProvider).requested = true;

    // A resize within the last 500ms may still be debounced.
    ref.read(windowGeometryProvider).flush();
    return bootstrap.host.exit.requestAppExit(
      bootstrap,
      ref.read(audioInitTrackerProvider),
    );
  }

  void _onFirstFrame() {
    boot.markFirstFrame();
    _uiReady = true;
    unawaited(bootstrap.host.window.revealWindow());
    log.info(
      'first frame visible',
      tag: 'boot',
      fields: <String, Object?>{
        'sinceProcessMs': boot.sinceProcessMs,
        'sinceMainMs': boot.elapsedMs,
      },
    );
    unawaited(
      ref
          .read(appBootProvider.notifier)
          .start(uiHooks: _reactions.resolvedUiHooks),
    );
  }

  /// Last line of defence for "the window closed but the process stays".
  ///
  /// The bounded cleanup, the audio settle step and the force-exit fallback live
  /// in the desktop exit port; the browser only gets best-effort pagehide
  /// cleanup.
  Future<AppExitResponse> _handleExitRequest() => handOverInstance();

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
}
