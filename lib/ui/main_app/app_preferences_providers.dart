import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';

/// Language selected in the settings drawer and used by `MaterialApp.locale`.
final appLanguageProvider = NotifierProvider<_AppLanguageNotifier, AppLanguage>(
  _AppLanguageNotifier.new,
);

class _AppLanguageNotifier extends Notifier<AppLanguage> {
  @override
  AppLanguage build() {
    final settings = ref.watch(appSettingsOrNullProvider);
    if (settings == null) {
      // Before boot there is nothing persisted to read; the splash still has
      // to render, and the bind below re-runs once settings arrive.
      return AppLanguage.auto;
    }

    final notifier = settings.languageNotifier;
    void listener() {
      state = notifier.value;
    }

    notifier.addListener(listener);
    ref.onDispose(() => notifier.removeListener(listener));
    return notifier.value;
  }

  /// Selects the language and persists it.
  AppLanguage get language => state;

  set language(AppLanguage value) {
    ref.read(appSettingsProvider).language = value;
  }
}

/// Theme mode selected in the topbar and used by `MaterialApp.themeMode`.
final appThemeModeProvider = NotifierProvider<_AppThemeModeNotifier, ThemeMode>(
  _AppThemeModeNotifier.new,
);

class _AppThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final settings = ref.watch(appSettingsOrNullProvider);
    if (settings == null) {
      return ThemeMode.light;
    }

    final notifier = settings.themeModeNotifier;
    void listener() {
      state = notifier.value;
    }

    notifier.addListener(listener);
    ref.onDispose(() => notifier.removeListener(listener));
    return notifier.value;
  }

  ThemeMode get themeMode => state;

  set themeMode(ThemeMode value) {
    ref.read(appSettingsProvider).themeMode = value;
  }

  void toggle() {
    themeMode = state == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
  }
}
