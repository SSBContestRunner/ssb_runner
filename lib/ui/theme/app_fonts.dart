import 'dart:async';

import 'package:flutter/foundation.dart';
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

const Map<AppFontScript, ({String prefix, String family})> _fontSpecs = {
  AppFontScript.japanese: (
    prefix: 'NotoSansSC-ja',
    family: japaneseCjkFontFamily,
  ),
  AppFontScript.simplifiedChinese: (
    prefix: 'NotoSansSC-zhHans',
    family: cjkFontFamily,
  ),
  AppFontScript.traditionalChinese: (
    prefix: 'NotoSansSC-zhHant',
    family: traditionalCjkFontFamily,
  ),
};

const List<String> _weightSuffixes = ['Regular', 'Medium', 'Bold'];

final Set<AppFontScript> _loadedScripts = <AppFontScript>{};
final Map<AppFontScript, Future<void>> _pending =
    <AppFontScript, Future<void>>{};

/// Asset reader used by [_load].
///
/// Tests replace it to observe the requested files or to fail a load without
/// breaking the bundle (docs/design/test_coverage_95_design.md §3, Seam #8).
@visibleForTesting
Future<ByteData> Function(String key)? debugAssetLoader;

/// Clears the per-script bookkeeping so each test starts from "nothing loaded".
@visibleForTesting
void resetAppFontsForTesting() {
  _loadedScripts.clear();
  _pending.clear();
  debugAssetLoader = null;
}

/// Whether the bundled font subset required by [locale] is already loaded.
///
/// Latin locales rely solely on Iosevka, which is declared in `pubspec.yaml`,
/// so they are always ready without downloading a CJK subset.
bool areAppFontsLoadedForLocale(Locale locale) {
  final script = appFontScriptForLocale(locale);
  return script == AppFontScript.latin || _loadedScripts.contains(script);
}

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
  final spec = _fontSpecs[script]!;

  try {
    final loader = FontLoader(spec.family);
    final loadAsset = debugAssetLoader ?? rootBundle.load;
    for (final weight in _weightSuffixes) {
      loader.addFont(loadAsset('fonts/noto/${spec.prefix}-$weight-sub.otf'));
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
