import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:ssb_runner/update/update.dart';
import 'package:toastification/toastification.dart';

class _StubBootNotifier extends AppBootNotifier {
  new(this._initial);

  final AppBootState _initial;
  final List<AppBootState> emitted = [];

  @override
  AppBootState build() => _initial;

  void emit(AppBootState next) {
    emitted.add(next);
    state = next;
  }
}

class _StubUpdateController extends UpdateController {
  int startCalls = 0;
  int consumeCalls = 0;

  @override
  UpdateUiState build() => const UpdateUiState();

  @override
  Future<void> start() async {
    startCalls++;
  }

  @override
  void consumeStartupOutcome() {
    consumeCalls++;
    final current = state;
    state = UpdateUiState(
      transfer: current.transfer,
      offer: current.offer,
      prefs: current.prefs,
      check: UpdateCheckInfo(
        lastCheckAt: current.check.lastCheckAt,
        lastFailure: current.check.lastFailure,
        checking: current.check.checking,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('main page starts updates on ready and shows startup outcomes', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    AppL10n.current = lookupAppLocalizations(const Locale('en'));
    AppInfo.version = '0.5.0';
    AppInfo.buildNumber = '500001';
    addTearDown(() => AppInfo.apply(null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs)
      ..contestId = 'CQ-WPX'
      ..stationCallsign = 'K1ABC';
    final database = AppDatabase(
      LazyDatabase(() async => throw StateError('unopened')),
    );
    final dxccManager = DxccManager(database: database);
    final inputHandler = ContestInputHandler();
    final dataManager = ContestDataManager(
      audio: ContestAudioPorts(
        audioLoader: AudioLoader(),
        audioPlayer: AudioPlayer(),
        appSettings: settings,
      ),
      storage: ContestStoragePorts(
        appDatabase: database,
        callsignLoader: CallsignLoader(),
        dxccManager: dxccManager,
      ),
      inputHandler: inputHandler,
    );
    final contestManager = ContestManager(contestDataManager: dataManager);
    addTearDown(contestManager.dispose);
    final bootNotifier = _StubBootNotifier(const AppBootLoading());
    final controller = _StubUpdateController();

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appBootProvider.overrideWith(() => bootNotifier),
          appSettingsProvider.overrideWithValue(settings),
          appDatabaseProvider.overrideWithValue(database),
          dxccManagerProvider.overrideWithValue(dxccManager),
          audioLoaderProvider.overrideWithValue(dataManager.audioLoader),
          audioPlayerProvider.overrideWithValue(dataManager.audioPlayer),
          audioOutputMonitorProvider.overrideWithValue(null),
          contestInputHandlerProvider.overrideWithValue(inputHandler),
          contestManagerProvider.overrideWithValue(contestManager),
          contestTimerProvider.overrideWithValue(contestManager.contestTimer),
          updateControllerProvider.overrideWith(() => controller),
        ],
        child: ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) {
              AppL10n.current = AppLocalizations.of(context);
              return child ?? const SizedBox.shrink();
            },
            home: const Scaffold(body: MainPage()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.startCalls, 0);

    bootNotifier.emit(AppBootReady(AppBootDeps(settings: settings)));
    await tester.pump();
    await tester.pump();
    expect(controller.startCalls, 1);

    controller.uiState = const UpdateUiState(
      check: UpdateCheckInfo(startupOutcome: UpdateStartupOutcome.succeeded),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Updated to v0.5.0'), findsOneWidget);
    expect(controller.consumeCalls, 1);
    expect(controller.uiState.check.startupOutcome, UpdateStartupOutcome.none);

    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .clearSnackBars();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    controller.uiState = const UpdateUiState(
      check: UpdateCheckInfo(startupOutcome: UpdateStartupOutcome.failed),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Update did not complete. Check the install log.'),
      findsOneWidget,
    );
    expect(controller.consumeCalls, 2);
  });
}
