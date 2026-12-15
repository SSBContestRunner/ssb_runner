import 'dart:ui';

import 'package:ssb_runner/settings/app_settings.dart';

/// Explicit locale for every language the settings offer. `auto` is absent on
/// purpose: it leaves resolution to the platform (`MaterialApp.locale == null`).
const Map<AppLanguage, Locale> _languageLocales = {
  AppLanguage.english: Locale('en'),
  AppLanguage.simplifiedChinese: Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hans',
  ),
  AppLanguage.traditionalChinese: Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hant',
  ),
  AppLanguage.japanese: Locale('ja'),
};

/// Locale for an explicit language choice; `auto` returns `null`.
Locale? appLanguageLocale(AppLanguage language) => _languageLocales[language];

/// Resolves the system locale list to one of the app's supported locales.
///
/// Flutter's default algorithm matches only by language when the system
/// locale has no script code, which would turn `zh_TW` into Simplified
/// Chinese. This resolver keeps the script/country distinction:
/// Traditional for `Hant` / TW / HK / MO, Simplified for every other `zh`.
Locale resolveAppLocale(List<Locale>? preferred, Iterable<Locale> supported) {
  final supportedList = supported.toList();
  if (supportedList.isEmpty) return const Locale('en');

  for (final locale in preferred ?? const <Locale>[]) {
    final resolved = _resolve(locale, supportedList);
    if (resolved != null) {
      return resolved;
    }
  }
  return _fallbackEnglish(supportedList);
}

Locale? _resolve(Locale locale, List<Locale> supported) =>
    switch (locale.languageCode) {
      'ja' => _match(supported, const Locale('ja')),
      'zh' => _resolveChinese(locale, supported),
      'en' => _match(supported, const Locale('en')),
      _ => null,
    };

Locale? _resolveChinese(Locale locale, List<Locale> supported) {
  final traditional =
      locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
  final target = Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: traditional ? 'Hant' : 'Hans',
  );
  return _match(supported, target) ??
      _match(supported, const Locale('zh')) ??
      _fallbackEnglish(supported);
}

Locale? _match(List<Locale> supported, Locale target) {
  for (final locale in supported) {
    if (locale.languageCode == target.languageCode &&
        locale.scriptCode == target.scriptCode) {
      return locale;
    }
  }
  return null;
}

Locale _fallbackEnglish(List<Locale> supported) => supported.firstWhere(
  (locale) => locale.languageCode == 'en',
  orElse: () => supported.first,
);
