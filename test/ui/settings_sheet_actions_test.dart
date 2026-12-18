import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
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
import 'package:ssb_runner/logging/log_paths.dart';
import 'package:ssb_runner/logging/log_session.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/database/database_status.dart';
import 'package:ssb_runner/platform/navigation/external_link.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/main_page/release_channel_controls.dart';
import 'package:ssb_runner/ui/main_page/settings_cubits.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

void _mockFileSelector(Future<Object?> Function(MethodCall call) handler) {
  const channel = MethodChannel('plugins.flutter.io/file_selector');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void _mockClipboard(Future<Object?> Function(MethodCall call) handler) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) {
          if (call.method == 'Clipboard.setData') {
            return handler(call);
          }
          return Future<Object?>.value();
        });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

List<int> _buildBackupZip({
  int? schemaVersion,
  String appVersion = '0.4.0',
  String buildNumber = '400002',
  int qsoId = 1,
  String callsign = 'K1ABC',
  List<TrainingRunReview> reviews = const <TrainingRunReview>[],
}) {
  final payload = <String, Object?>{
    'format': 'ssb-runner-history',
    'formatVersion': 1,
    'schemaVersion': schemaVersion ?? appDatabaseSchemaVersion,
    'appVersion': appVersion,
    'buildNumber': buildNumber,
    'exportedAt': DateTime.utc(2026, 12, 1, 12, 30).toIso8601String(),
    'counts': <String, int>{
      'qso': 1,
      'eventLog': 0,
      'sessionReview': reviews.length,
    },
    'qso': <Map<String, Object?>>[
      <String, Object?>{
        'id': qsoId,
        'utcInSeconds': 1700000000,
        'runId': 'run-1',
        'stationCallsign': 'BI1QJQ',
        'callsign': callsign,
        'callsignCorrect': callsign,
        'exchange': '59 001',
        'exchangeCorrect': '59 001',
        'accentDir': 'US',
        'phonicType': 'standard',
        'callPhonicDirs': null,
        'exchangePhonicDirs': null,
      },
    ],
    'eventLog': const <Object?>[],
    'sessionReviews': <String>[for (final review in reviews) review.encode()],
  };
  final archive = Archive()
    ..addFile(ArchiveFile.string('history.json', jsonEncode(payload)));
  return ZipEncoder().encode(archive);
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    if (condition()) {
      return;
    }
    if (!DateTime.now().isBefore(deadline)) {
      fail('Timed out after $timeout waiting for $description');
    }
  }
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 5),
}) => _pumpUntil(
  tester,
  () => finder.evaluate().isNotEmpty,
  description: finder.toString(),
  timeout: timeout,
);

typedef _SheetHarness = ({
  AppSettings settings,
  AppDatabase database,
  ContestSettingCubit contestCubit,
});

Future<_SheetHarness> _pumpSheet(
  WidgetTester tester, {
  Key? sheetKey,
  SettingsTab initialTab = SettingsTab.contestStation,
  bool loadDxcc = false,
  void Function(AppSettings settings)? configure,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  final settings = AppSettings(prefs: prefs);
  configure?.call(settings);
  final database = AppDatabase(NativeDatabase.memory());
  final dxccManager = DxccManager(database: database);
  if (loadDxcc) {
    await dxccManager.loadDxcc();
  }
  final inputHandler = ContestInputHandler();
  final dataManager = ContestDataManager(
    audioLoader: AudioLoader(),
    audioPlayer: AudioPlayer(),
    appSettings: settings,
    appDatabase: database,
    callsignLoader: CallsignLoader(),
    dxccManager: dxccManager,
    inputHandler: inputHandler,
  );
  final manager = ContestManager(contestDataManager: dataManager);
  final runningCubit = MainSettingsCubit(contestManager: manager);
  final contestCubit = ContestSettingCubit(appSettings: settings);
  final stationCubit = StationCallsignCubit(appSettings: settings);
  final optionsCubit = TrainingOptionsCubit(settings);

  await tester.pumpWidget(
    ToastificationWrapper(
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AppSettings>.value(value: settings),
            RepositoryProvider<DxccManager>.value(value: dxccManager),
            RepositoryProvider<ContestManager>.value(value: manager),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<MainSettingsCubit>.value(value: runningCubit),
              BlocProvider<ContestSettingCubit>.value(value: contestCubit),
              BlocProvider<StationCallsignCubit>.value(value: stationCubit),
              BlocProvider<TrainingOptionsCubit>.value(value: optionsCubit),
            ],
            child: Scaffold(
              body: SettingsSheet(key: sheetKey, initialTab: initialTab),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

  addTearDown(() async {
    await runningCubit.close();
    await contestCubit.close();
    await stationCubit.close();
    await optionsCubit.close();
    await database.close();
  });

  return (settings: settings, database: database, contestCubit: contestCubit);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late LogLocation? previousLocation;
  late List<String> previousHeader;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    previousLocation = LogSession.location;
    previousHeader = LogSession.headerLines;
  });

  tearDown(() {
    PlatformCapabilities.resetForTesting();
    debugReadDatabaseStorageStatus = null;
    AppInfo.apply(null);
    AppInfo.debugResetBuildInfo();
    debugOpenExternalUrl = openExternalUrl;
    debugNavigateToUrl = navigateToUrl;
    LogSession.location = previousLocation;
    LogSession.headerLines = previousHeader;
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  testWidgets('showSettingsSheet opens the animated drawer on requested tab', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs);
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final dxccManager = DxccManager(database: database);
    final dataManager = ContestDataManager(
      audioLoader: AudioLoader(),
      audioPlayer: AudioPlayer(),
      appSettings: settings,
      appDatabase: database,
      callsignLoader: CallsignLoader(),
      dxccManager: dxccManager,
      inputHandler: ContestInputHandler(),
    );
    final manager = ContestManager(contestDataManager: dataManager);
    final runningCubit = MainSettingsCubit(contestManager: manager);
    final contestCubit = ContestSettingCubit(appSettings: settings);
    final stationCubit = StationCallsignCubit(appSettings: settings);
    final optionsCubit = TrainingOptionsCubit(settings);
    addTearDown(() {
      unawaited(runningCubit.close());
      unawaited(contestCubit.close());
      unawaited(stationCubit.close());
      unawaited(optionsCubit.close());
    });

    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AppSettings>.value(value: settings),
              RepositoryProvider<DxccManager>.value(value: dxccManager),
              RepositoryProvider<ContestManager>.value(value: manager),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<MainSettingsCubit>.value(value: runningCubit),
                BlocProvider<ContestSettingCubit>.value(value: contestCubit),
                BlocProvider<StationCallsignCubit>.value(value: stationCubit),
                BlocProvider<TrainingOptionsCubit>.value(value: optionsCubit),
              ],
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showSettingsSheet(
                      context,
                      initialTab: SettingsTab.audio,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SettingsSheet), findsOneWidget);
    expect(find.text('Play test sound'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsSheet), findsNothing);
  });

  testWidgets('hides low-volume warning switch on web', (tester) async {
    PlatformCapabilities.debugIsWebOverride = true;
    await _pumpSheet(tester, initialTab: SettingsTab.audio);

    expect(find.text('Play test sound'), findsOneWidget);
    expect(find.text('Warn about low volume'), findsNothing);
  });

  testWidgets('practice seed dialog copies, toggles locks, and saves seeds', (
    tester,
  ) async {
    String? copiedSeed;
    _mockClipboard((call) async {
      final args = call.arguments as Map<Object?, Object?>;
      copiedSeed = args['text'] as String?;
      return null;
    });

    final harness = await _pumpSheet(tester, initialTab: SettingsTab.training);

    await tester.tap(find.text('Practice seed').first);
    await tester.pumpAndSettle();

    // Empty copy button exits without writing to clipboard.
    await tester.tap(find.text('Copy question seed'));
    await tester.pump();
    expect(copiedSeed, isNull);

    await tester.enterText(
      find.widgetWithText(TextField, 'Question seed'),
      '12345',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Audio seed'),
      '67890',
    );
    await tester.tap(find.text('Lock question seed'));
    await tester.tap(find.text('Lock audio seed'));
    await tester.pump();

    await tester.tap(find.text('Copy question seed'));
    await tester.pump();
    expect(copiedSeed, '12345');

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(harness.settings.questionSeed, 12345);
    expect(harness.settings.audioSeed, 67890);
    expect(harness.settings.lockQuestionSeed, isTrue);
    expect(harness.settings.lockAudioSeed, isTrue);
    expect(harness.settings.pendingQuestionSeed, 12345);
    expect(harness.settings.pendingAudioSeed, 67890);
    expect(harness.settings.practiceSeedSummary, contains('12345'));
  });

  testWidgets(
    'selects contest from dropdown, edits callsign, and edits text exchange',
    (tester) async {
      final harness = await _pumpSheet(
        tester,
        loadDxcc: true,
        configure: (settings) => settings.stationCallsign = 'W1AW',
      );

      await tester.tap(find.byType(SettingsSelectField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ARRL DX').last);
      await tester.pumpAndSettle();
      expect(harness.contestCubit.state.id, 'ARRL-DX');

      await tester.enterText(
        find.byKey(const Key('station-callsign')),
        'K1TTT',
      );
      await tester.pump();
      expect(harness.settings.stationCallsign, 'K1TTT');

      await tester.enterText(
        find.widgetWithText(TextField, 'State/Province'),
        'MA',
      );
      await tester.pump();
      expect(
        harness.settings.stationExchangeConfig('ARRL-DX')['stateProvince'],
        'MA',
      );
    },
  );

  testWidgets(
    'system panel switches language, verbose logging, storage status, build info, and diagnostics',
    (tester) async {
      final logs = Directory.systemTemp.createTempSync('ssb_sheet_diag');
      addTearDown(() => logs.deleteSync(recursive: true));
      LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
      LogSession.headerLines = const <String>['os=test'];

      var saveCalls = 0;
      _mockClipboard((_) async => null);
      _mockFileSelector((call) async {
        if (call.method == 'getSavePath') {
          saveCalls++;
        }
        return null;
      });

      final openedUrls = <Uri>[];
      final navigatedUrls = <Uri>[];
      debugOpenExternalUrl = (uri) {
        openedUrls.add(uri);
        return true;
      };
      debugNavigateToUrl = (uri) {
        navigatedUrls.add(uri);
        return true;
      };
      AppInfo.apply(
        PackageInfo(
          appName: 'SSB Runner',
          packageName: 'com.ssbrunner.app',
          version: '0.4.0',
          buildNumber: '400002',
        ),
      );
      AppInfo.debugOverrideBuildInfo(
        gitCommit: 'abcdef1234567890abcdef1234567890abcdef12',
        releaseChannel: 'nightly',
        channelSwitchUrl: 'https://app.ssbrunner.com',
      );

      debugReadDatabaseStorageStatus = () async => const DatabaseStorageStatus(
        applicable: true,
        persistent: true,
        usage: 500,
        quota: 2 * 1024 * 1024 * 1024,
      );

      final harness = await _pumpSheet(tester, initialTab: SettingsTab.system);
      expect(find.text('History storage'), findsOneWidget);
      expect(find.textContaining('500 B of 2.0 GB used'), findsOneWidget);
      expect(find.textContaining('abcdef1'), findsOneWidget);
      expect(find.text('Switch to Stable'), findsOneWidget);

      await tester.tap(find.text('Build & channel'));
      await tester.pump();
      expect(openedUrls, isNotEmpty);

      await tester.ensureVisible(find.text('Switch to Stable'));
      await tester.tap(find.text('Switch to Stable'));
      await tester.pump();
      expect(navigatedUrls, <Uri>[Uri.parse('https://app.ssbrunner.com')]);

      await tester.tap(find.text('Verbose logging'));
      await tester.pump();
      expect(harness.settings.verboseLogging, isTrue);

      await tester.tap(find.text('Copy diagnostics'));
      await _pumpUntilFound(tester, find.text('Diagnostics copied'));
      expect(find.text('Diagnostics copied'), findsOneWidget);

      await tester.tap(find.text('Export logs'));
      await _pumpUntil(
        tester,
        () => saveCalls == 1,
        description: 'log export save dialog',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Log export failed'), findsNothing);

      await tester.tap(find.byType(SettingsSelectField<AppLanguage>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('日本語').last);
      await tester.pumpAndSettle();
      expect(harness.settings.language, AppLanguage.japanese);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('storage status formats KB/MB and omits usage when unknown', (
    tester,
  ) async {
    debugReadDatabaseStorageStatus = () async => const DatabaseStorageStatus(
      applicable: true,
      usage: 2048,
      quota: 50 * 1024 * 1024,
    );
    await _pumpSheet(tester, initialTab: SettingsTab.system);
    expect(find.textContaining('2.0 KB of 50.0 MB used'), findsOneWidget);

    debugReadDatabaseStorageStatus = () async =>
        const DatabaseStorageStatus(applicable: true);
    AppInfo.debugOverrideBuildInfo(
      gitCommit: 'abcdef1234567890abcdef1234567890abcdef12',
      releaseChannel: 'stable',
      channelSwitchUrl: 'https://nightly.ssbrunner.com',
    );
    await _pumpSheet(
      tester,
      sheetKey: UniqueKey(),
      initialTab: SettingsTab.system,
    );
    expect(find.text('Best effort only — back up regularly'), findsOneWidget);
    expect(find.text('Switch to Nightly'), findsOneWidget);
  });

  testWidgets('backups history to zip, handles cancel and failure', (
    tester,
  ) async {
    final target = Directory.systemTemp.createTempSync('ssb_sheet_backup');
    addTearDown(() => target.deleteSync(recursive: true));
    final backupPath = '${target.path}/backup.zip';

    String? saveTarget;
    var throwOnSave = false;
    var saveCalls = 0;
    _mockFileSelector((call) async {
      if (call.method == 'getSavePath') {
        saveCalls++;
        if (throwOnSave) {
          throw PlatformException(code: 'disk_error');
        }
        return saveTarget;
      }
      return null;
    });

    await _pumpSheet(tester, initialTab: SettingsTab.system);

    // Cancel path
    await tester.tap(find.text('Back up history'));
    await _pumpUntil(
      tester,
      () => saveCalls == 1,
      description: 'history backup save dialog cancel',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('History backup failed'), findsNothing);

    // Success path
    saveTarget = backupPath;
    await tester.tap(find.text('Back up history'));
    await _pumpUntilFound(
      tester,
      find.text('History backup exported · 0 QSOs'),
    );
    expect(find.text('History backup exported · 0 QSOs'), findsOneWidget);
    expect(File(backupPath).existsSync(), isTrue);

    // Failure path
    throwOnSave = true;
    await tester.tap(find.text('Back up history'));
    await _pumpUntilFound(tester, find.text('History backup failed'));
    expect(find.text('History backup failed'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'restores history through confirmation, cancel, and error paths',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('ssb_sheet_restore');
      addTearDown(() => dir.deleteSync(recursive: true));

      final validFile = File('${dir.path}/valid.zip')
        ..writeAsBytesSync(
          _buildBackupZip(
            callsign: 'JA1XYZ',
            reviews: [
              TrainingRunReview(
                metadata: TrainingRunMetadata(
                  runId: 'run-1',
                  contestId: 'CQ-WPX',
                  contestName: 'CQ WPX',
                  modeId: 'run',
                  difficultyId: 'hard',
                  questionSeed: 77,
                  audioSeed: 88,
                  startedAt: DateTime.utc(2026, 12, 2),
                ),
                endedAt: DateTime.utc(2026, 12, 2, 0, 5),
                qsoCount: 10,
                correctCount: 9,
                callsignErrors: 1,
                exchangeErrors: 0,
                score: 25,
              ),
            ],
          ),
        );
      final noVersionFile = File('${dir.path}/noversion.zip')
        ..writeAsBytesSync(_buildBackupZip(appVersion: '', buildNumber: ''));
      final shortVersionFile = File('${dir.path}/shortversion.zip')
        ..writeAsBytesSync(_buildBackupZip(buildNumber: ''));
      final newerFile = File('${dir.path}/newer.zip')
        ..writeAsBytesSync(_buildBackupZip(schemaVersion: 9999));
      final badFile = File('${dir.path}/bad.zip')
        ..writeAsBytesSync(utf8.encode('not-a-zip'));

      String? pickedPath;
      var throwOnOpen = false;
      var openCalls = 0;
      _mockFileSelector((call) async {
        if (call.method == 'openFile') {
          openCalls++;
          if (throwOnOpen) {
            throw PlatformException(code: 'picker_failed');
          }
          final currentPath = pickedPath;
          return currentPath == null ? null : <String>[currentPath];
        }
        return null;
      });

      final harness = await _pumpSheet(tester, initialTab: SettingsTab.system);

      // 1. Cancel file picker
      await tester.tap(find.text('Restore history'));
      await _pumpUntil(
        tester,
        () => openCalls == 1,
        description: 'history restore file picker cancel',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Restore this backup?'), findsNothing);

      // 2. Empty version + cancel confirm dialog
      pickedPath = noVersionFile.path;
      await tester.tap(find.text('Restore history'));
      await _pumpUntilFound(tester, find.text('Restore this backup?'));
      expect(find.text('Restore this backup?'), findsOneWidget);
      expect(find.textContaining('app —'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // 3. Version without buildNumber + cancel confirm dialog
      pickedPath = shortVersionFile.path;
      await tester.tap(find.text('Restore history'));
      await _pumpUntilFound(tester, find.textContaining('app v0.4.0'));
      expect(find.textContaining('app v0.4.0'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // 4. Full version + confirm restore
      pickedPath = validFile.path;
      await tester.tap(find.text('Restore history'));
      await _pumpUntilFound(tester, find.textContaining('v0.4.0·400002'));
      expect(find.textContaining('v0.4.0·400002'), findsOneWidget);
      await tester.tap(find.text('Replace history'));
      await _pumpUntilFound(tester, find.text('History restored · 1 QSOs'));
      expect(find.text('History restored · 1 QSOs'), findsOneWidget);
      final qsos = await harness.database
          .select(harness.database.qsoTable)
          .get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'JA1XYZ');
      expect(harness.settings.sessionHistory, hasLength(1));

      // 5. Open Past sessions dialog and tap restored session to arm replay
      await tester.tap(find.text('Past sessions'));
      await tester.pumpAndSettle();
      expect(find.text('CQ WPX · Run'), findsOneWidget);
      await tester.tap(find.text('CQ WPX · Run'));
      await tester.pumpAndSettle();
      expect(harness.settings.pendingReplay?.questionSeed, 77);
      expect(
        find.text('Next session will replay practice seed 77.'),
        findsOneWidget,
      );

      // 6. Newer version backup rejected
      pickedPath = newerFile.path;
      await tester.tap(find.text('Restore history'));
      await _pumpUntilFound(
        tester,
        find.text(
          'This backup was created by a newer app version and cannot be imported.',
        ),
      );
      expect(
        find.text(
          'This backup was created by a newer app version and cannot be imported.',
        ),
        findsOneWidget,
      );

      // 7. Invalid backup rejected
      pickedPath = badFile.path;
      await tester.tap(find.text('Restore history'));
      await _pumpUntilFound(
        tester,
        find.text('This file is not a valid SSB Runner history backup.'),
      );
      expect(
        find.text('This file is not a valid SSB Runner history backup.'),
        findsOneWidget,
      );

      // 8. Picker throws generic error
      throwOnOpen = true;
      await tester.tap(find.text('Restore history'));
      await _pumpUntilFound(tester, find.text('History restore failed'));
      expect(find.text('History restore failed'), findsOneWidget);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    },
  );
}
