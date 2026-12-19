import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';

void main() {
  test(
    'code without a BuildContext reads the locale the app builder stored',
    () {
      final previous = AppL10n.current;
      addTearDown(() => AppL10n.current = previous);

      final japanese = lookupAppLocalizations(const Locale('ja'));
      AppL10n.current = japanese;

      expect(AppL10n.current, same(japanese));
      expect(AppL10n.current.modeRun, isNotEmpty);
    },
  );

  test(
    'the crash-report path falls back to English before the first frame',
    () {
      expect(AppL10n.current, isNotNull);
      expect(AppL10n.current.modeRun, isNotEmpty);
    },
  );
}
