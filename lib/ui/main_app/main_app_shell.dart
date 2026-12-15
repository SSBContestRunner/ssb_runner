import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/platform/crash/crash_navigator_key.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';
import 'package:ssb_runner/ui/main_app/app_preferences_providers.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

/// Theming, localization and the gesture gate of the application.
class MainAppShell extends ConsumerWidget {
  const new({
    required this.bootstrap,
    required this.home,
    this.appliedLanguage = AppLanguage.auto,
    super.key,
  });

  final MainAppBootstrap bootstrap;

  /// Content shown once the localization delegates are installed.
  final Widget home;

  /// Language whose font subset is ready to paint.
  final AppLanguage appliedLanguage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(appThemeModeProvider);

    return Listener(
      behavior: HitTestBehavior.translucent,
      // The browser only allows audio to start inside a user gesture, so the
      // first click anywhere unlocks the engine instead of waiting for the run
      // button to do it.
      onPointerDown: (_) => _unlockAudioOnGesture(bootstrap),
      child: ToastificationWrapper(
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          title: 'SSB Runner',
          locale: appLanguageLocale(appliedLanguage),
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
          home: home,
        ),
      ),
    );
  }
}

/// Starts audio on the first user gesture when boot could not do it.
void _unlockAudioOnGesture(MainAppBootstrap bootstrap) {
  if (bootstrap.media.monitor.startsAudioDuringBoot()) {
    return;
  }
  unawaited(bootstrap.media.engine.initAudio());
}
