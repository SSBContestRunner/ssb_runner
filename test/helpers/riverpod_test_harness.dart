import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

/// A [ProviderContainer] that is disposed automatically at the end of the test.
///
/// Retries are disabled so a failing provider surfaces immediately instead of
/// entering Riverpod 3's exponential backoff.
ProviderContainer createTestContainer({List<Override> overrides = const []}) {
  return ProviderContainer.test(retry: (_, _) => null, overrides: overrides);
}

/// Pumps [child] inside the same root widgets every production page expects:
/// a `ProviderScope`, the toast overlay and a localized `MaterialApp`.
Future<void> pumpScopedApp(
  WidgetTester tester,
  Widget child, {
  List<Override> overrides = const [],
  Locale locale = const Locale('en'),
  ThemeMode themeMode = ThemeMode.light,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: overrides,
      child: ToastificationWrapper(
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: themeMode,
          builder: (context, appChild) {
            AppL10n.current = AppLocalizations.of(context);
            return appChild ?? const SizedBox.shrink();
          },
          home: child,
        ),
      ),
    ),
  );
}
