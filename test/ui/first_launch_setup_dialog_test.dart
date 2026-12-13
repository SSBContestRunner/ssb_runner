import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/qso_log_providers.dart';
import 'package:ssb_runner/ui/main_app/main_app_bootstrap.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import 'test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('opens automatically on a fresh install', (tester) async {
    await _pumpMainPage(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byKey(const Key('firstLaunchCallsignField')), findsOneWidget);
    expect(find.byKey(const Key('firstLaunchDurationField')), findsOneWidget);
    // D3: a fresh install never prefills a duration, not even `0`.
    expect(_fieldText(tester, 'firstLaunchDurationField'), isEmpty);
    expect(_fieldText(tester, 'firstLaunchCallsignField'), isEmpty);
  });

  testWidgets('stays closed when the prompt is not enabled', (tester) async {
    await _pumpMainPage(tester, enableFirstLaunchPrompt: false);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('2 to fix'), findsOneWidget);
  });

  testWidgets('an upgraded user with both values sees no prompt', (
    tester,
  ) async {
    await _pumpMainPage(
      tester,
      configure: (settings) {
        settings
          ..stationCallsign = 'BI1QJQ'
          ..contestDuration = 30;
      },
    );

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('the callsign is uppercased, filtered and capped', (
    tester,
  ) async {
    await _pumpMainPage(tester);
    final field = find.byKey(const Key('firstLaunchCallsignField'));

    expect(
      tester.widget<TextField>(field).textCapitalization,
      TextCapitalization.characters,
    );

    await tester.enterText(field, 'bi1qjq!');
    await tester.pump();
    expect(_fieldText(tester, 'firstLaunchCallsignField'), 'BI1QJQ');

    await tester.enterText(field, 'a' * 20);
    await tester.pump();
    expect(_fieldText(tester, 'firstLaunchCallsignField'), 'A' * 15);
  });

  testWidgets('blur commits a callsign left lowercase by the IME', (
    tester,
  ) async {
    await _pumpMainPage(tester);
    final field = find.byKey(const Key('firstLaunchCallsignField'));
    final input = tester.widget<TextField>(field);
    input.focusNode!.requestFocus();
    await tester.pump();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'bg1xyz',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      ),
    );
    await tester.pump();
    expect(_fieldText(tester, 'firstLaunchCallsignField'), 'bg1xyz');

    input.focusNode!.unfocus();
    await tester.pump();

    expect(_fieldText(tester, 'firstLaunchCallsignField'), 'BG1XYZ');
    expect(input.controller!.value.composing, TextRange.empty);
  });

  testWidgets('empty fields show inline errors and write nothing', (
    tester,
  ) async {
    final settings = await _pumpMainPage(tester);

    await tester.tap(find.byKey(const Key('firstLaunchConfirmButton')));
    await tester.pump();

    expect(find.text('Please set station callsign'), findsOneWidget);
    expect(
      find.text('Duration must be set and greater than 0'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(settings.stationCallsign, isEmpty);
    expect(settings.contestDuration, 0);
    expect(settings.firstLaunchSetupDismissed, isFalse);

    // Fixing a field clears its error immediately.
    await tester.enterText(
      find.byKey(const Key('firstLaunchCallsignField')),
      'BI1QJQ',
    );
    await tester.pump();
    expect(find.text('Please set station callsign'), findsNothing);
  });

  testWidgets('zero and out-of-range durations are rejected', (tester) async {
    final settings = await _pumpMainPage(tester);
    final duration = find.byKey(const Key('firstLaunchDurationField'));

    await tester.enterText(duration, '0');
    await tester.tap(find.byKey(const Key('firstLaunchConfirmButton')));
    await tester.pump();
    expect(
      find.text('Duration must be set and greater than 0'),
      findsOneWidget,
    );
    expect(settings.contestDuration, 0);

    await tester.enterText(duration, '121');
    await tester.pump();
    await tester.tap(find.byKey(const Key('firstLaunchConfirmButton')));
    await tester.pump();
    expect(find.text('Max duration is 120 minutes'), findsOneWidget);
    expect(settings.contestDuration, 0);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('finishing setup saves the values and readies the console', (
    tester,
  ) async {
    final settings = await _pumpMainPage(tester);

    await tester.enterText(
      find.byKey(const Key('firstLaunchCallsignField')),
      'bi1qjq',
    );
    await tester.enterText(
      find.byKey(const Key('firstLaunchDurationField')),
      '30',
    );
    await tester.tap(find.byKey(const Key('firstLaunchConfirmButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.stationCallsign, 'BI1QJQ');
    expect(settings.contestDuration, 30);
    expect(settings.firstLaunchSetupDismissed, isTrue);
    expect(find.textContaining('BI1QJQ'), findsWidgets);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('2 to fix'), findsNothing);
  });

  testWidgets('Enter in the duration field submits the form', (tester) async {
    final settings = await _pumpMainPage(tester);

    await tester.enterText(
      find.byKey(const Key('firstLaunchCallsignField')),
      'BI1QJQ',
    );
    await tester.enterText(
      find.byKey(const Key('firstLaunchDurationField')),
      '15',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.contestDuration, 15);
    expect(settings.firstLaunchSetupDismissed, isTrue);
  });

  testWidgets('Set up later dismisses and persists without values', (
    tester,
  ) async {
    final prefs = await _newPrefs();
    final settings = await _pumpMainPage(tester, prefs: prefs);

    await tester.tap(find.byKey(const Key('firstLaunchLaterButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.stationCallsign, isEmpty);
    expect(settings.contestDuration, 0);
    expect(settings.firstLaunchSetupDismissed, isTrue);
    expect(find.text('2 to fix'), findsOneWidget);

    // A fresh page over the same storage must not prompt again.
    await _pumpMainPage(tester, prefs: prefs);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Escape dismisses and persists the skip', (tester) async {
    final settings = await _pumpMainPage(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.firstLaunchSetupDismissed, isTrue);
    expect(settings.stationCallsign, isEmpty);
  });

  testWidgets('a barrier tap dismisses and persists the skip', (tester) async {
    final settings = await _pumpMainPage(tester);

    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.firstLaunchSetupDismissed, isTrue);
    expect(settings.contestDuration, 0);
  });

  for (final locale in const [
    Locale('en'),
    Locale('zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale('ja'),
  ]) {
    for (final size in const [Size(1108, 772), Size(900, 640)]) {
      testWidgets('the dialog fits $locale at '
          '${size.width.toInt()}x${size.height.toInt()} (1.3x)', (
        tester,
      ) async {
        await _pumpMainPage(tester, locale: locale, size: size, textScale: 1.3);

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Blur the autofocused field so the cursor timer stops, then drop
        // the tree before the test ends.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('the dialog renders in the dark theme', (tester) async {
    await _pumpMainPage(tester, dark: true);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });
}

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

Future<SharedPreferencesWithCache> _newPrefs() =>
    SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );

Future<AppSettings> _pumpMainPage(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  Locale locale = const Locale('en'),
  double textScale = 1,
  bool enableFirstLaunchPrompt = true,
  bool dark = false,
  SharedPreferencesWithCache? prefs,
  void Function(AppSettings settings)? configure,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await _ensureAppFonts(tester);

  final resolvedPrefs = prefs ?? await _newPrefs();
  final settings = AppSettings(prefs: resolvedPrefs);
  configure?.call(settings);
  final database = _createNeverOpenedDatabase();
  final dxccManager = DxccManager(database: database);
  final bootstrap = MainAppBootstrap(
    createDatabase: () => database,
    createAudioLoader: AudioLoader.new,
    createAudioPlayer: AudioPlayer.new,
    createCallsignLoader: CallsignLoader.new,
    createDxccManager: (_) => dxccManager,
    createGeometry: WindowGeometryController.new,
  );

  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        appBootstrapProvider.overrideWithValue(bootstrap),
        appBootProvider.overrideWith(() => _ReadyBootNotifier(settings)),
        // The QSO log's voice replay is unrelated to the setup dialog; its real
        // notifier reads a provider inside `onDispose`
        // (`lib/state/qso_log_providers.dart`), which Riverpod 3 forbids while
        // a container is being torn down.
        qsoVoiceReplayProvider.overrideWith(_IdleVoiceReplayNotifier.new),
      ],
      child: ToastificationWrapper(
        child: MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: MainPage(enableFirstLaunchPrompt: enableFirstLaunchPrompt),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 300));
  return settings;
}

/// Boots straight to `AppBootReady` so `appSettingsProvider` resolves the
/// injected instance without running the real startup sequence.
class _ReadyBootNotifier extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}

/// An always-idle replay state, so the dialog test does not wire the audio
/// replay service of the QSO log.
class _IdleVoiceReplayNotifier extends QsoVoiceReplayNotifier {
  @override
  QsoVoiceReplayState build() => const QsoVoiceReplayState();
}

bool _appFontsLoaded = false;

Future<void> _ensureAppFonts(WidgetTester tester) async {
  if (_appFontsLoaded) return;
  _appFontsLoaded = true;
  await tester.runAsync(() async {
    await loadBundledTestFonts();
  });
  // Flush the `fontsChange` transient frame callback before subsequent work.
  await tester.pump();
}

AppDatabase? _neverOpenedDatabase;

AppDatabase _createNeverOpenedDatabase() =>
    _neverOpenedDatabase ??= AppDatabase(
      LazyDatabase(
        () async =>
            throw StateError('The layout widgets must not touch the database.'),
      ),
    );
