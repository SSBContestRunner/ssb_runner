import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/session/session_run_button.dart';
import 'package:toastification/toastification.dart';

import '../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppSettings settings;
  late AppDatabase database;
  late ContestManager manager;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  setUp(() async {
    settings = AppSettings(
      prefs: await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      ),
    );
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
    resetAudioBootstrapForTesting();
  });

  /// The engine the desktop pre-flight unlocks; pointing the seam at a ready
  /// engine keeps the real SoLoud FFI out of the widget test.
  void installReadyAudio() {
    debugAudioBootstrapHooks = AudioBootstrapHooks(
      isInitialized: () => true,
      init: () async {},
      environment: const <String, String>{},
    );
  }

  ContestManager buildManager(RunStartResult result) => _FakeContestManager(
    contestDataManager: ContestDataManager(
      audio: ContestAudioPorts(
        audioLoader: AudioLoader(),
        audioPlayer: AudioPlayer(),
        appSettings: settings,
      ),
      storage: ContestStoragePorts(
        appDatabase: database,
        callsignLoader: CallsignLoader(),
        dxccManager: DxccManager(database: database),
      ),
      inputHandler: ContestInputHandler(),
    ),
    result: result,
  );

  Future<void> pumpButton(WidgetTester tester) async {
    await pumpScopedApp(
      tester,
      const Scaffold(
        body: SessionRunButton(
          status: SessionStatus(phase: ContestSessionPhase.idle, issues: []),
          hasPendingReplay: false,
          hasPendingChallenge: false,
        ),
      ),
      overrides: [
        appBootProvider.overrideWith(() => _ReadyBootNotifier(settings)),
        appDatabaseProvider.overrideWithValue(database),
        contestManagerProvider.overrideWithValue(manager),
      ],
    );
    await tester.pump();
  }

  testWidgets('a started run re-arms the standby floor and stays quiet', (
    tester,
  ) async {
    installReadyAudio();
    manager = buildManager(
      const RunStartResult(
        started: true,
        outcome: RunStartOutcome(source: RunPlanSource.settings),
      ),
    );
    await pumpButton(tester);

    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();

    expect(find.text('Start training'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an abandoned challenge is reported instead of started silently',
    (tester) async {
      installReadyAudio();
      manager = buildManager(
        const RunStartResult(
          started: true,
          outcome: RunStartOutcome(
            source: RunPlanSource.settings,
            abortedReason: ReplayAbortReason.challengeInvalid,
            replayContestName: 'CQ WPX',
          ),
        ),
      );
      await pumpButton(tester);

      await tester.tap(find.text('Start training'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The challenge from CQ WPX could not be started, so a normal session '
          'started instead.',
        ),
        findsOneWidget,
      );

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}

class _FakeContestManager extends ContestManager {
  new({required super.contestDataManager, required this.result});

  final RunStartResult result;

  @override
  Future<RunStartResult> startContest() async => result;
}

class _ReadyBootNotifier extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}
