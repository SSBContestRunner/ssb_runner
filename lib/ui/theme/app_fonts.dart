import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// Which bundled CJK subset the current locale needs.
enum AppFontScript { latin, japanese, simplifiedChinese, traditionalChinese }

AppFontScript appFontScriptForLocale(Locale locale) {
  if (locale.languageCode == 'ja') {
    return AppFontScript.japanese;
  }
  if (locale.languageCode == 'zh') {
    final traditional =
        locale.scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
    return traditional
        ? AppFontScript.traditionalChinese
        : AppFontScript.simplifiedChinese;
  }
  return AppFontScript.latin;
}

const Map<AppFontScript, String> _filePrefix = {
  AppFontScript.japanese: 'NotoSansSC-ja',
  AppFontScript.simplifiedChinese: 'NotoSansSC-zhHans',
  AppFontScript.traditionalChinese: 'NotoSansSC-zhHant',
};

/// Distinct families avoid two loaded languages colliding on one family name.
const Map<AppFontScript, String> _family = {
  AppFontScript.japanese: japaneseCjkFontFamily,
  AppFontScript.simplifiedChinese: cjkFontFamily,
  AppFontScript.traditionalChinese: traditionalCjkFontFamily,
};

const List<String> _weightSuffixes = ['Regular', 'Medium', 'Bold'];

final Set<AppFontScript> _loadedScripts = <AppFontScript>{};
final Map<AppFontScript, Future<void>> _pending =
    <AppFontScript, Future<void>>{};

/// Loads the CJK subset for [locale], if it needs one.
///
/// English uses Iosevka only, so no CJK font is downloaded at all. The call is
/// idempotent and safe to make from both the startup path and a language
/// change.
Future<void> loadAppFontsForLocale(Locale locale) {
  final script = appFontScriptForLocale(locale);
  if (script == AppFontScript.latin || _loadedScripts.contains(script)) {
    return Future<void>.value();
  }
  return _pending[script] ??= _load(script);
}

Future<void> _load(AppFontScript script) async {
  final prefix = _filePrefix[script];
  if (prefix == null) {
    return;
  }

  try {
    final family = _family[script];
    if (family == null) {
      return;
    }
    final loader = FontLoader(family);
    for (final weight in _weightSuffixes) {
      loader.addFont(rootBundle.load('fonts/noto/$prefix-$weight-sub.otf'));
    }
    await loader.load();
    _loadedScripts.add(script);
  } on Object catch (error, stackTrace) {
    log.warn(
      'CJK font subset failed to load',
      tag: 'ui',
      fields: <String, Object?>{'script': script.name},
      error: error,
      stackTrace: stackTrace,
    );
  } finally {
    // The pending entry is bookkeeping for the load above, so its completed
    // future is intentionally dropped instead of awaited.
    _pending.remove(script)?.ignore();
  }
}

/// Loads the subset for the browser/OS locale before the first Flutter frame.
///
/// The HTML loader covers this download, so the splash never renders CJK text
/// with a platform font while the bundled subset is still arriving.
Future<void> loadInitialAppFonts() {
  final resolved = resolveAppLocale(
    WidgetsBinding.instance.platformDispatcher.locales,
    AppLocalizations.supportedLocales,
  );
  return loadAppFontsForLocale(resolved);
}
