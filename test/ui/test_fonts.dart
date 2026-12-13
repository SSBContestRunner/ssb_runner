import 'package:flutter/services.dart';

/// Loads the real Iosevka and every per-language CJK subset for widget tests.
///
/// The union face is no longer bundled; loading all language subsets keeps
/// tests that render several locales covered by one family, matching the
/// production fallback chain.
Future<void> loadBundledTestFonts() async {
  await (FontLoader('Iosevka')
        ..addFont(rootBundle.load('fonts/Iosevka-Regular-sub.ttf'))
        ..addFont(rootBundle.load('fonts/Iosevka-Bold-sub.ttf')))
      .load();

  const families = {
    'zhHans': 'Noto Sans SC',
    'zhHant': 'Noto Sans TC',
    'ja': 'Noto Sans JP',
  };
  for (final entry in families.entries) {
    final loader = FontLoader(entry.value);
    for (final weight in const ['Regular', 'Medium', 'Bold']) {
      loader.addFont(
        rootBundle.load('fonts/noto/NotoSansSC-${entry.key}-$weight-sub.otf'),
      );
    }
    await loader.load();
  }
}
