import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(resetAppFontsForTesting);

  group('appFontScriptForLocale', () {
    test('maps Latin, Japanese, Simplified and Traditional Chinese', () {
      expect(appFontScriptForLocale(const Locale('en')), AppFontScript.latin);
      expect(
        appFontScriptForLocale(const Locale('ja')),
        AppFontScript.japanese,
      );
      expect(
        appFontScriptForLocale(const Locale('zh')),
        AppFontScript.simplifiedChinese,
      );
      expect(
        appFontScriptForLocale(const Locale('zh', 'CN')),
        AppFontScript.simplifiedChinese,
      );
      expect(
        appFontScriptForLocale(
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ),
        AppFontScript.traditionalChinese,
      );
      for (final country in const ['TW', 'HK', 'MO']) {
        expect(
          appFontScriptForLocale(Locale('zh', country)),
          AppFontScript.traditionalChinese,
        );
      }
    });
  });

  group('areAppFontsLoadedForLocale', () {
    test('Latin locales are always ready without a download', () {
      expect(areAppFontsLoadedForLocale(const Locale('en')), isTrue);
      expect(areAppFontsLoadedForLocale(const Locale('en', 'HK')), isTrue);
    });

    test('CJK locales are not ready until their subset is loaded', () async {
      const hans = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
      const hant = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      const ja = Locale('ja');
      expect(areAppFontsLoadedForLocale(hans), isFalse);
      expect(areAppFontsLoadedForLocale(hant), isFalse);
      expect(areAppFontsLoadedForLocale(ja), isFalse);

      final sampleBytes = File('fonts/noto/NotoSansSC-ja-Regular-sub.otf')
          .readAsBytesSync();
      debugAssetLoader = (_) async => ByteData.sublistView(sampleBytes);
      await loadAppFontsForLocale(ja);

      expect(areAppFontsLoadedForLocale(ja), isTrue);
      expect(areAppFontsLoadedForLocale(hans), isFalse);
      expect(areAppFontsLoadedForLocale(hant), isFalse);
    });

    test(
      'failed loads stay unready and reset restores unready state',
      () async {
        const hans = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
        final sampleBytes = File('fonts/noto/NotoSansSC-zhHans-Regular-sub.otf')
            .readAsBytesSync();
        var shouldFail = true;
        debugAssetLoader = (key) async {
          if (shouldFail && key.contains('Regular')) {
            throw StateError('asset read failed');
          }
          return ByteData.sublistView(sampleBytes);
        };

        await loadAppFontsForLocale(hans);
        expect(areAppFontsLoadedForLocale(hans), isFalse);

        shouldFail = false;
        await loadAppFontsForLocale(hans);
        expect(areAppFontsLoadedForLocale(hans), isTrue);

        resetAppFontsForTesting();
        expect(areAppFontsLoadedForLocale(hans), isFalse);
      },
    );
  });

  group('loadAppFontsForLocale', () {
    test('skips asset loading for Latin locales', () async {
      var calls = 0;
      debugAssetLoader = (_) async {
        calls++;
        return ByteData(0);
      };

      await loadAppFontsForLocale(const Locale('en'));

      expect(calls, 0);
    });

    test('loads CJK weights once and caches subsequent calls', () async {
      final requested = <String>[];
      final sampleBytes = File('fonts/noto/NotoSansSC-ja-Regular-sub.otf')
          .readAsBytesSync();
      debugAssetLoader = (key) async {
        requested.add(key);
        return ByteData.sublistView(sampleBytes);
      };

      await loadAppFontsForLocale(const Locale('ja'));
      await loadAppFontsForLocale(const Locale('ja'));

      expect(requested, const <String>[
        'fonts/noto/NotoSansSC-ja-Regular-sub.otf',
        'fonts/noto/NotoSansSC-ja-Medium-sub.otf',
        'fonts/noto/NotoSansSC-ja-Bold-sub.otf',
      ]);
    });

    test('deduplicates concurrent loads for the same script', () async {
      var calls = 0;
      final sampleBytes = File('fonts/noto/NotoSansSC-zhHans-Regular-sub.otf')
          .readAsBytesSync();
      debugAssetLoader = (_) async {
        calls++;
        return ByteData.sublistView(sampleBytes);
      };

      await Future.wait([
        loadAppFontsForLocale(const Locale('zh', 'CN')),
        loadAppFontsForLocale(const Locale('zh')),
      ]);

      expect(calls, 3);
    });

    test('clears pending state on failure so a retry can succeed', () async {
      var shouldFail = true;
      var attempts = 0;
      final sampleBytes = File('fonts/noto/NotoSansSC-zhHant-Regular-sub.otf')
          .readAsBytesSync();
      debugAssetLoader = (key) async {
        attempts++;
        if (shouldFail && key.contains('Regular')) {
          throw StateError('asset read failed');
        }
        return ByteData.sublistView(sampleBytes);
      };

      await loadAppFontsForLocale(const Locale('zh', 'TW'));
      // Only fails on the first weight if we want to avoid unawaited rejections
      // on the remaining FontLoader futures.
      expect(attempts, 3);

      shouldFail = false;
      await loadAppFontsForLocale(const Locale('zh', 'HK'));
      expect(attempts, 6);

      // Now cached, so another Traditional Chinese locale does not reload.
      await loadAppFontsForLocale(const Locale('zh', 'MO'));
      expect(attempts, 6);
    });
  });

  test('loadInitialAppFonts resolves the platform dispatcher locale', () async {
    final requested = <String>[];
    final sampleBytes = File('fonts/noto/NotoSansSC-ja-Regular-sub.otf')
        .readAsBytesSync();
    debugAssetLoader = (key) async {
      requested.add(key);
      return ByteData.sublistView(sampleBytes);
    };

    final dispatcher = TestWidgetsFlutterBinding.instance.platformDispatcher
      ..localesTestValue = const <Locale>[Locale('ja')];
    addTearDown(dispatcher.clearLocalesTestValue);

    await loadInitialAppFonts();

    expect(requested, const <String>[
      'fonts/noto/NotoSansSC-ja-Regular-sub.otf',
      'fonts/noto/NotoSansSC-ja-Medium-sub.otf',
      'fonts/noto/NotoSansSC-ja-Bold-sub.otf',
    ]);
  });

  test('falls back to rootBundle when debugAssetLoader is null', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugAssetLoader = null;

    await expectLater(loadAppFontsForLocale(const Locale('ko')), completes);
    await expectLater(loadAppFontsForLocale(const Locale('ko')), completes);
  });
}
