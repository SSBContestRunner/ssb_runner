import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

/// A challenge token from the golden vectors, so the payload really decodes.
String _challengeToken() {
  final fixtures = jsonDecode(
    File('test/fixtures/share_payload_vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final vectors = fixtures['vectors'] as List<dynamic>;
  return (vectors.first as Map<String, dynamic>)['token'] as String;
}

AppDatabase _unopenedDatabase() => AppDatabase(
  LazyDatabase(
    () async => throw StateError('the wiring must not touch the database'),
  ),
);

/// Drives the session streams without audio, database writes or a real run.
class _FakeContestManager extends ContestManager {
  new({required super.contestDataManager});

  final _phases = StreamController<ContestSessionPhase>.broadcast();
  final _reviews = StreamController<TrainingRunReview>.broadcast();

  bool running = false;
  ContestSessionPhase phase = ContestSessionPhase.idle;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  @override
  ContestSessionPhase get sessionPhase => phase;

  @override
  Stream<TrainingRunReview> get reviewStream => _reviews.stream;

  @override
  bool get isContestRunning => running;

  void emitPhase(ContestSessionPhase phase) => _phases.add(phase);

  void emitReview() {
    _reviews.add(
      TrainingRunReview.fromQsos(
        metadata: TrainingRunMetadata(
          session: const TrainingSession(
            contestId: 'CQ-WPX',
            contestName: 'CQ WPX',
            modeId: 'run',
            difficultyId: 'standard',
          ),
          environment: const TrainingRunEnvironment(
            seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
          ),
          start: TrainingRunStart(
            runId: 'run-1',
            startedAt: DateTime.utc(2026, 12, 14),
          ),
        ),
        qsos: const <QsoTableData>[],
        score: 0,
        timing: TrainingRunTiming(endedAt: DateTime.now().toUtc()),
      ),
    );
  }

  Future<void> close() async {
    await _phases.close();
    await _reviews.close();
  }
}

class _Wiring {
  new({
    required this.settings,
    required this.manager,
    required this.published,
    required this.tracker,
  });

  final AppSettings settings;
  final _FakeContestManager manager;

  /// Every state the page published to the waiting tab.
  final List<SingleInstanceState> published;
  final SingleInstanceStateTracker tracker;

  int installs = 0;
  int handovers = 0;
  SingleInstanceShutdown? shutdown;
  SingleInstanceChallengeHandler? offerChallenge;

  void install({
    required SingleInstanceShutdown shutdown,
    required SingleInstanceChallengeHandler offerChallenge,
  }) {
    installs++;
    this.shutdown = shutdown;
    this.offerChallenge = offerChallenge;
  }
}

Future<_Wiring> _pumpMainPage(
  WidgetTester tester, {
  bool withHandover = true,
}) async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  final settings = AppSettings(prefs: prefs);
  final database = _unopenedDatabase();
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
  final manager = _FakeContestManager(contestDataManager: dataManager);
  addTearDown(manager.close);

  final published = <SingleInstanceState>[];
  final tracker = SingleInstanceStateTracker(publish: published.add);
  addTearDown(tracker.dispose);

  final wiring = _Wiring(
    settings: settings,
    manager: manager,
    published: published,
    tracker: tracker,
  );

  final page = MainPage(
    onHandover: withHandover ? () async => wiring.handovers++ : null,
    installSingleInstance: wiring.install,
  );

  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        appDatabaseProvider.overrideWithValue(database),
        dxccManagerProvider.overrideWithValue(dxccManager),
        audioLoaderProvider.overrideWithValue(dataManager.audioLoader),
        audioOutputMonitorProvider.overrideWithValue(null),
        contestManagerProvider.overrideWithValue(manager),
        contestTimerProvider.overrideWithValue(manager.contestTimer),
        singleInstanceStateTrackerProvider.overrideWithValue(tracker),
      ],
      child: ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) {
            AppL10n.current = AppLocalizations.of(context);
            return child ?? const SizedBox.shrink();
          },
          home: Scaffold(body: page),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return wiring;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    AppL10n.current = lookupAppLocalizations(const Locale('en'));
  });

  tearDown(() {
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  testWidgets(
    'publishes state and previews challenges forwarded by another tab',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final wiring = await _pumpMainPage(tester);

      expect(wiring.installs, 1);
      final shutdown = wiring.shutdown;
      final offerChallenge = wiring.offerChallenge;
      expect(shutdown, isNotNull);
      expect(offerChallenge, isNotNull);

      // A value that does not decode never arms anything.
      expect(offerChallenge!('not-a-challenge'), isFalse);

      final token = 'v1:${_challengeToken()}';
      expect(offerChallenge(token), isTrue);
      expect(wiring.settings.pendingChallenge, isNull);
      // The same request must not replace the open preview.
      expect(offerChallenge(token), isFalse);
      // The forwarded legacy message reaches the visible read-only preview.
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('shareProtocolPreviewDialog')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('shareProtocolClose')));
      await tester.pump();

      // A live run always wins over a request from another tab.
      wiring.manager.running = true;
      expect(offerChallenge(token), isFalse);

      // The page publishes what it is doing so a waiting tab can decide whether
      // a takeover is safe.
      expect(wiring.tracker.state, SingleInstanceState.idle);

      // Phase and review events reach the tracker without errors.
      wiring.manager
        ..emitPhase(ContestSessionPhase.running)
        ..emitPhase(ContestSessionPhase.paused)
        ..emitPhase(ContestSessionPhase.resuming)
        ..emitPhase(ContestSessionPhase.idle);
      await tester.pump();
      expect(wiring.tracker.state, SingleInstanceState.saving);

      wiring.manager.emitReview();
      await tester.pump();
      expect(
        wiring.tracker.state,
        SingleInstanceState.idle,
        reason: 'the review event closes the saving window',
      );
      expect(wiring.published, <SingleInstanceState>[
        SingleInstanceState.idle,
        SingleInstanceState.training,
        SingleInstanceState.paused,
        SingleInstanceState.saving,
        SingleInstanceState.idle,
      ]);
      expect(tester.takeException(), isNull);

      await shutdown!();
      expect(wiring.handovers, 1);

      // A run that started after the takeover was accepted cancels the handover
      // instead of letting the cleanup close the database under it.
      wiring.manager.phase = ContestSessionPhase.running;
      await expectLater(shutdown(), throwsStateError);
      expect(wiring.handovers, 1);
      wiring.manager.phase = ContestSessionPhase.idle;

      // Unmounting releases the subscriptions and the saving-window timer.
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('does not install the coordinator without a handover', (
    tester,
  ) async {
    final wiring = await _pumpMainPage(tester, withHandover: false);

    expect(wiring.installs, 0);
    expect(tester.takeException(), isNull);
  });
}
