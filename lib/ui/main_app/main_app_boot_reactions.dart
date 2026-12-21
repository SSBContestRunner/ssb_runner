import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/ui/main_app/deferred_ui_prefetch.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';
import 'package:toastification/toastification.dart';

/// Side effects that follow the boot state and the selected language.
class MainAppBootReactions {
  const new({required this.ref, required this.bootstrap});

  final WidgetRef ref;
  final MainAppBootstrap bootstrap;

  /// Boot hooks wired with production defaults when [MainAppBootstrap.ui] is
  /// unset.
  UiBootHooks get resolvedUiHooks => UiBootHooks(
    loadFonts: bootstrap.ui?.loadFonts ?? loadAppFontsForLocale,
    areFontsLoaded: bootstrap.ui?.areFontsLoaded ?? areAppFontsLoadedForLocale,
    prefetchDeferredUi:
        bootstrap.ui?.prefetchDeferredUi ?? prefetchDeferredUiForSettings,
  );

  /// Reacts to a finished boot: starts the monitor, prefetches deferred UI,
  /// surfaces a non-fatal warning and arms a web challenge.
  void handleBootState(AppBootState state) {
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

    bootstrap.media.monitor.startAudioMonitor();
    final settings = state.deps.settings;
    final shareFragment = bootstrap.host.process.takeWebShareFragment();
    if (shareFragment.conflict) {
      _showChallengeToast(
        AppL10n.current.shareWebChallengeFailed,
        ToastificationType.warning,
      );
    } else if (shareFragment.raw != null) {
      _applyWebShare(shareFragment.raw!);
    } else {
      _applyWebChallenge(settings);
    }
    final prefetch =
        bootstrap.ui?.prefetchDeferredUi ?? prefetchDeferredUiForSettings;
    unawaited(prefetch(settings));

    final warning = state.deps.warning;
    if (warning != null) {
      // The overlay may not be mounted yet when startup finishes before the
      // first frame.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showStartupWarning(warning),
      );
    }
  }

  /// Resolves the effective [Locale] for [language].
  Locale resolveLocaleFor(AppLanguage language) {
    final explicit = appLanguageLocale(language);
    return resolvePlatformLocales(explicit == null ? null : <Locale>[explicit]);
  }

  /// Resolves a platform locale list against supported locales.
  Locale resolvePlatformLocales(List<Locale>? locales) => resolveAppLocale(
    locales ?? WidgetsBinding.instance.platformDispatcher.locales,
    AppLocalizations.supportedLocales,
  );

  /// Whether the bundled font subset required by [resolved] is already ready.
  bool areFontsLoaded(Locale resolved) =>
      (bootstrap.ui?.areFontsLoaded ?? areAppFontsLoadedForLocale)(resolved);

  /// Loads the font subset for [resolved].
  Future<void> loadFonts(Locale resolved) =>
      (bootstrap.ui?.loadFonts ?? loadAppFontsForLocale)(resolved);

  /// Previews a `#share=` token captured by the browser shell before boot.
  ///
  /// The URL is cleaned only after the preview accepted the raw token, so a
  /// refresh keeps an invalid or conflicting link intact.
  void _applyWebShare(String raw) {
    final preview = readWebSharePreview(raw);
    if (!preview.readable) {
      _showChallengeToast(
        AppL10n.current.shareWebChallengeFailed,
        ToastificationType.warning,
      );
      return;
    }
    ref.read(shareProtocolPreviewProvider.notifier).preview = preview;
    _showChallengeToast(
      AppL10n.current.shareWebChallengeLoaded,
      ToastificationType.info,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      bootstrap.host.process.confirmWebShareFragment();
    });
  }

  /// Arms a challenge delivered through `?challenge=` on the web build.
  ///
  /// Native builds return absent; the query string is consumed (and removed)
  /// before the first run so a refresh cannot re-arm it.
  void _applyWebChallenge(AppSettings settings) {
    final query = bootstrap.host.process.takeWebChallengeQuery();
    if (!query.present) {
      return;
    }
    final payload = query.payload;
    if (payload == null) {
      final preview = readWebChallengePreview(query.raw ?? '');
      if (preview.readable) {
        ref.read(shareProtocolPreviewProvider.notifier).preview = preview;
        _showChallengeToast(
          AppL10n.current.shareWebChallengeLoaded,
          ToastificationType.info,
        );
        return;
      }
      _showChallengeToast(
        AppL10n.current.shareWebChallengeFailed,
        ToastificationType.warning,
      );
      return;
    }
    settings.armChallenge(PendingChallenge.fromPayload(payload));
    _showChallengeToast(
      AppL10n.current.shareWebChallengeLoaded,
      ToastificationType.info,
    );
  }

  void _showChallengeToast(String message, ToastificationType type) {
    toastification.show(
      title: Text(message),
      autoCloseDuration: const Duration(seconds: 6),
      type: type,
      style: ToastificationStyle.fillColored,
    );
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
