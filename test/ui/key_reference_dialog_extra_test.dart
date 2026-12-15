import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_page/key_bindings_dialog.dart';
import 'package:ssb_runner/ui/main_page/key_reference_dialog.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('a running session hides the editor and explains the lock', (
    tester,
  ) async {
    final settings = await _createSettings();
    await _openReference(tester, settings, canCustomize: false);

    expect(find.text('Keyboard reference'), findsOneWidget);
    expect(find.text('Customize function keys'), findsNothing);
    expect(
      find.text("Function keys can't be changed while a session runs."),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Escape dismisses the reference dialog', (tester) async {
    final settings = await _createSettings();
    await _openReference(tester, settings);

    expect(find.byType(KeyReferenceDialog), findsOneWidget);

    // Focus has to be inside the dialog for the shortcut to see the key.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(KeyReferenceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling the key editor keeps the stored bindings', (
    tester,
  ) async {
    final prefs = await _createPrefs();
    final settings = AppSettings(prefs: prefs);
    final before = [
      for (final binding in settings.functionKeyBindings)
        binding.action?.id ?? 'spare',
    ];
    await _openReference(tester, settings);

    await tester.tap(find.text('Customize function keys'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(KeyBindingsDialog), findsNothing);
    expect(find.byType(KeyReferenceDialog), findsOneWidget);
    expect(
      [
        for (final binding in settings.functionKeyBindings)
          binding.action?.id ?? 'spare',
      ],
      before,
      reason: 'cancelling must not write the draft',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rejected save keeps the editor open and explains why', (
    tester,
  ) async {
    final prefs = await _createPrefs();
    final settings = _RejectingSettings(prefs: prefs);
    await _openReference(tester, settings);

    await tester.tap(find.text('Customize function keys'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(KeyBindingsDialog), findsOneWidget);
    expect(
      find.text('Each command needs a different function key.'),
      findsOneWidget,
    );
    expect(settings.saveAttempts, 1);
    expect(tester.takeException(), isNull);
  });
}

/// Refuses every write, which is what the dialog sees when the settings layer
/// normalises the draft into something else.
class _RejectingSettings extends AppSettings {
  new({required super.prefs});

  int saveAttempts = 0;

  @override
  Future<bool> setFunctionKeyBindings(List<FunctionKeyBinding> bindings) async {
    saveAttempts++;
    return false;
  }
}

Future<void> _openReference(
  WidgetTester tester,
  AppSettings settings, {
  bool canCustomize = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showKeyReferenceDialog(
                context,
                settings: settings,
                canCustomize: canCustomize,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<SharedPreferencesWithCache> _createPrefs() {
  return SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
}

Future<AppSettings> _createSettings() async =>
    AppSettings(prefs: await _createPrefs());
