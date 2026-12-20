import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_run_spec.dart';
import 'package:ssb_runner/contest_run/new/contest_running_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/session_panel.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import '../helpers/qso_result_fixture.dart';
import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  tearDown(() {
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  testWidgets('pause and continue drive the session phase', (tester) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.running);
    await harness.pump(tester);

    expect(find.text('Pause training'), findsOneWidget);
    await tester.tap(find.text('Pause training'));
    await tester.pump();

    expect(harness.manager.pauseCalls, 1);
    expect(find.text('Continue training'), findsOneWidget);
    expect(
      find.text('Input and shortcuts are locked · the log is read-only'),
      findsOneWidget,
    );

    await tester.tap(find.text('Continue training'));
    await tester.pump();

    expect(harness.manager.resumeCalls, 1);
    expect(find.byKey(const Key('resumeStrip')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });

  testWidgets('a paused run ends with its logged QSO count in the body', (
    tester,
  ) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.paused);
    await harness.pump(tester);
    harness.records.setRows(2);
    await tester.pump();

    await tester.tap(find.text('End session'));
    await tester.pumpAndSettle();

    expect(find.text('End this session?'), findsOneWidget);
    expect(
      find.text(
        'Ending stops this practice run: unfinished questions and remaining '
        'time are lost. The 2 QSOs already logged are kept and saved to the '
        'review.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('End and view review'));
    await tester.pumpAndSettle();

    expect(harness.manager.stopCalls, 1);
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });

  testWidgets('the score, multiplier and rate follow their streams', (
    tester,
  ) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.running);
    harness.manager.qsoTimes = const [0, 150];
    await harness.pump(tester);

    expect(find.text('---'), findsOneWidget, reason: 'no sample yet');

    harness.manager.pushRunId('run-1');
    // The score provider re-binds to the new run's manager when the run id
    // lands, so let that rebuild settle before emitting on its streams.
    await _pumpDerived(tester);
    harness.score.emit(
      raw: ScoreData(count: 1234, multiple: 1200, score: 1600),
      verified: ScoreData(count: 1234, multiple: 1200, score: 1500),
    );
    await _pumpDerived(tester);

    expect(find.text('1,500'), findsOneWidget, reason: 'verified score');
    expect(find.text('1,600'), findsOneWidget, reason: 'raw score');
    expect(find.text('1,234'), findsOneWidget, reason: 'QSO count');
    expect(find.text('1,200'), findsOneWidget, reason: 'multiplier');

    // Five minutes and two contacts: 2 / 300 s * 3600 = 24.0 QSO/h.
    harness.timer.emit(const Duration(minutes: 5));
    await _pumpDerived(tester);

    expect(find.text('24.0'), findsOneWidget);
    expect(find.text('/h'), findsOneWidget);

    // No QSO logged yet: the rate stays unknown instead of showing 0.0.
    harness.manager.qsoTimes = const <int>[];
    harness.timer.emit(const Duration(minutes: 6));
    await _pumpDerived(tester);
    expect(find.text('---'), findsOneWidget);

    // Six samples switch to the rolling five-QSO window:
    // 5 contacts over 300 s = 60.0 QSO/h.
    harness.manager.qsoTimes = const [0, 60, 120, 180, 240, 300];
    harness.timer.emit(const Duration(minutes: 9));
    await _pumpDerived(tester);
    expect(find.text('60.0'), findsOneWidget);

    harness.timer.emit(Duration.zero);
    await _pumpDerived(tester);

    expect(find.text('---'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });

  testWidgets('an oversized header drops metadata instead of overflowing', (
    tester,
  ) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.running);
    await harness.pump(tester, textScale: 2.2);

    final header = find.byKey(const Key('sessionHeaderMetadata'));
    expect(header, findsOneWidget);
    final labels = tester
        .widgetList<Text>(
          find.descendant(of: header, matching: find.byType(Text)),
        )
        .map((text) => text.data)
        .where((data) => data != ' · ')
        .toList();

    expect(labels, <String>[
      'CQ WW',
    ], reason: 'the duration is dropped first, the contest name survives');
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });

  testWidgets('start runs the audio preflight and explains a dropped replay', (
    tester,
  ) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.idle);
    await harness.pump(tester);

    expect(find.text('Start training'), findsOneWidget);
    // The audio bootstrap performs real platform work, so it has to run
    // outside the fake-async zone.
    await tester.runAsync(() async {
      await tester.tap(find.text('Start training'));
      await _waitForStart(harness.manager);
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(harness.manager.startCalls, 1);
    expect(
      find.text(
        'Replay of CQ WPX could not start; a new session uses your current '
        'settings.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });

  testWidgets('installs immersive key guard when starting on web', (
    tester,
  ) async {
    PlatformCapabilities.debugIsWebOverride = true;
    addTearDown(PlatformCapabilities.resetForTesting);

    final harness = await _Harness.create(phase: ContestSessionPhase.idle);
    await harness.pump(tester);

    await tester.runAsync(() async {
      await tester.tap(find.text('Start training'));
      await _waitForStart(harness.manager);
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(harness.manager.startCalls, 1);
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });
  testWidgets('a settling run shows the saving label and note', (tester) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.settling);
    await harness.pump(tester);

    expect(find.text('Saving'), findsWidgets);
    expect(find.text('Saving this run…'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await harness.tearDown(tester);
  });
}

Future<void> _waitForStart(_PanelManager manager) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (manager.startCalls == 0 && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  await Future<void>.delayed(const Duration(milliseconds: 50));
}

/// The score and rate values travel through a chain of derived providers, and
/// the rate lookup is asynchronous, so give the pipeline a few frames to settle
/// before asserting on the rendered numbers.
Future<void> _pumpDerived(WidgetTester tester) async {
  for (var index = 0; index < 3; index++) {
    await tester.pump();
  }
}

class _HarnessTimer extends ContestTimer {
  new() : super(onContestEnd: () {});

  final _controller = StreamController<Duration>.broadcast();

  @override
  Stream<Duration> get elapseTimeStream => _controller.stream;

  void emit(Duration elapsed) => _controller.add(elapsed);

  void dispose() => unawaited(_controller.close());
}

class _FakeScoreManager implements ScoreManager {
  final _raw = StreamController<ScoreData>.broadcast();
  final _verified = StreamController<ScoreData>.broadcast();

  @override
  String get contestId => 'run-1';

  @override
  String get stationCallsign => 'BI1QJQ';

  @override
  ScoreCalculator get scoreCalculator => throw UnimplementedError();

  @override
  StreamController<ScoreData> get rawScoreDataStream => _raw;

  @override
  StreamController<ScoreData> get verifiedScoreDataStream => _verified;

  @override
  void addQso(List<QsoTableData> qsos, QsoTableData submitQso) {}

  void emit({required ScoreData raw, required ScoreData verified}) {
    _raw.add(raw);
    _verified.add(verified);
  }

  void dispose() {
    unawaited(_raw.close());
    unawaited(_verified.close());
  }
}

class _PanelManager extends ContestManager {
  new({required super.contestDataManager});

  final _phases = StreamController<ContestSessionPhase>.broadcast();
  final _runIds = StreamController<String>.broadcast();

  ContestSessionPhase phase = ContestSessionPhase.idle;
  List<int> qsoTimes = const <int>[];
  int pauseCalls = 0;
  int resumeCalls = 0;
  int stopCalls = 0;
  int startCalls = 0;

  @override
  ContestSessionPhase get sessionPhase => phase;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  @override
  Stream<String> get contestRunIdStream => _runIds.stream;

  @override
  bool get isContestRunning => phase != ContestSessionPhase.idle;

  @override
  String myExchangeFor(int qsoNumber) => '599';

  @override
  Future<List<int>> recentCurrentRunQsoTimes({int limit = 6}) async => qsoTimes;

  void pushPhase(ContestSessionPhase next) {
    phase = next;
    _phases.add(next);
  }

  void pushRunId(String runId) => _runIds.add(runId);

  @override
  void pauseContest({String reason = 'button'}) {
    pauseCalls++;
    pushPhase(ContestSessionPhase.paused);
  }

  @override
  void beginResume() {
    resumeCalls++;
    pushPhase(ContestSessionPhase.resuming);
  }

  @override
  void stopContest({String reason = 'stopped'}) {
    stopCalls++;
    pushPhase(ContestSessionPhase.idle);
  }

  @override
  Future<RunStartResult> startContest() async {
    startCalls++;
    return const RunStartResult(
      started: true,
      outcome: RunStartOutcome(
        source: RunPlanSource.settings,
        abortedReason: ReplayAbortReason.eventsMissing,
        replayContestName: 'CQ WPX',
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_phases.close());
    unawaited(_runIds.close());
    super.dispose();
  }
}

/// The session card reads the QSO rows from [qsoRecordListProvider]; this fake
/// stands in for the database-backed notifier so each test controls the count.
class _FakeRecordNotifier extends QsoRecordListNotifier {
  List<QsoResult> _rows = const [];

  @override
  List<QsoResult> build() => _rows;

  void setRows(int count) {
    _rows = [for (var index = 0; index < count; index++) qsoResultFixture()];
    state = _rows;
  }
}

class _Harness {
  new({
    required this.settings,
    required this.dataManager,
    required this.manager,
    required this.timer,
    required this.score,
    required this.running,
    required this.records,
  });

  static Future<_Harness> create({required ContestSessionPhase phase}) async {
    final settings = (await createTestSettings())
      ..stationCallsign = 'BI1QJQ'
      ..contestId = 'CQ-WW-SSB'
      ..contestDuration = 25
      ..setStationExchangeValue('CQ-WW-SSB', 'cqZone', '5');
    final dataManager = buildTestDataManager(settings);
    final manager = _PanelManager(contestDataManager: dataManager)
      ..phase = phase;
    final score = _FakeScoreManager();
    final running = _FakeRunning(scoreManager: score);
    manager.contestRunningManager = running;
    return _Harness(
      settings: settings,
      dataManager: dataManager,
      manager: manager,
      timer: _HarnessTimer(),
      score: score,
      running: running,
      records: _FakeRecordNotifier(),
    );
  }

  final AppSettings settings;
  final ContestDataManager dataManager;
  final _PanelManager manager;
  final _HarnessTimer timer;
  final _FakeScoreManager score;
  final _FakeRunning running;
  final _FakeRecordNotifier records;

  Future<void> pump(WidgetTester tester, {double textScale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appSettingsProvider.overrideWithValue(settings),
          appDatabaseProvider.overrideWithValue(neverOpenedDatabase),
          dxccManagerProvider.overrideWithValue(dataManager.dxccManager),
          audioLoaderProvider.overrideWithValue(manager.audioLoader),
          audioOutputMonitorProvider.overrideWithValue(null),
          contestManagerProvider.overrideWithValue(manager),
          contestTimerProvider.overrideWithValue(timer),
          qsoRecordListProvider.overrideWith(() => records),
        ],
        child: ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: const Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(width: 372, height: 620, child: SessionPanel()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> tearDown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    manager.dispose();
    timer.dispose();
    score.dispose();
  }
}

class _FakeRunning
    with WidgetsBindingObserver
    implements ContestRunningManager {
  new({required this.scoreManager});

  @override
  final ScoreManager scoreManager;

  @override
  final String runId = 'run-1';

  @override
  ContestRunSpec get spec => ContestRunSpec(
    runId: runId,
    mode: TrainingMode.run,
    difficulty: difficulty,
    seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 0),
  );

  @override
  ContestEngineDeps get deps => throw UnimplementedError();

  @override
  ContestRunCallbacks get callbacks => throw UnimplementedError();

  @override
  AppLifecyclePort get lifecycle => throw UnimplementedError();

  @override
  ResolvedDifficulty get difficulty =>
      TrainingDifficulty.standard.resolve(TrainingMode.run);

  @override
  SingleCallRunState get currentState => WaitingCallCopy(
    copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
  );

  @override
  Stream<SingleCallRunState> get stateStream =>
      const Stream<SingleCallRunState>.empty();

  @override
  Stream<OperationEvent> get ignoredShortcutStream =>
      const Stream<OperationEvent>.empty();

  @override
  ContestOperationEventHandler get contestOperationEventHandler =>
      throw UnimplementedError();

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  void stop() {}
}
