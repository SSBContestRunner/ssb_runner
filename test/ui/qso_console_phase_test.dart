import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_run_spec.dart';
import 'package:ssb_runner/contest_run/new/contest_running_manager.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/qso_console.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

import '../helpers/riverpod_test_harness.dart';
import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  final hints = <(SingleCallRunState, String, bool)>[
    (
      WaitingCallCopy(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'Listening — copy his call, then Enter',
      true,
    ),
    (
      HeRepeatingCall(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        lastSentCall: 'A1AAA',
      ),
      'Call not copied — press Enter to submit, or AGN to repeat',
      true,
    ),
    (
      HeAskingMyExchange(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        lastSentCall: 'A1AAA',
        isPlayMyCall: false,
      ),
      'He wants your serial — type it, Enter to send; CQ abandons the round',
      true,
    ),
    (
      WaitingHisExchange(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        lastSentCall: 'A1AAA',
      ),
      'Report sent — type his serial, then Enter; AGN repeats',
      true,
    ),
    (
      SendingMyReport(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        draft: const MyReportDraft(
          submitCall: 'A1AAA',
          myExchange: '59 001',
          includeCall: false,
        ),
        returnState: WaitingCallCopy(
          copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        ),
      ),
      'Sending your report…',
      true,
    ),
    (
      SigningOff(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        submission: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'QSO complete — starting the next one',
      false,
    ),
    (
      SpListeningCq(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'Listening — Enter to pounce, CQ for another CQ',
      false,
    ),
    (
      SpWaitingHisExchange(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'He answered — copy his serial, then Enter; AGN repeats',
      false,
    ),
    (
      SpSigningOff(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        submission: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        myExchange: '59 001',
      ),
      'Signing off — the next CQ follows',
      false,
    ),
  ];

  for (final (state, hint, canAbandon) in hints) {
    testWidgets('${state.runtimeType} shows its own hint', (tester) async {
      final harness = await _Harness.create(state: state);

      await harness.pump(tester);

      expect(find.byKey(const Key('phase-hint')), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(
        find.text('Abandon round'),
        canAbandon ? findsOneWidget : findsNothing,
        reason: 'only a mid-QSO phase can be abandoned',
      );
      expect(tester.takeException(), isNull);
      await harness.tearDown(tester);
    });
  }

  testWidgets('ending the run hides the hint row again', (tester) async {
    final harness = await _Harness.create();
    await harness.pump(tester);

    expect(find.byKey(const Key('phase-hint')), findsOneWidget);

    harness.pushRunning(false);
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('phase-hint')), findsNothing);
    expect(find.text('Abandon round'), findsNothing);
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('Space moves the caret during a run', (tester) async {
    final harness = await _Harness.create();
    await harness.pump(tester);

    await _expectSpaceSwitches(tester, harness);
    expect(tester.takeException(), isNull);
  });

  // The input-control bridge lives in `qsoInputControlProvider`, outside the
  // console notifier that rebuilds when a run starts, so a standby console must
  // keep switching too.
  testWidgets('Space moves the caret on a standby console', (tester) async {
    final harness = await _Harness.create();
    await harness.pump(tester, startRunning: false);

    await _expectSpaceSwitches(tester, harness);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the contest type decides which received characters are kept', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);

    final exchange = find.byKey(const Key('received-exchange-field'));
    await tester.enterText(exchange, 'K1.AB');
    await tester.pump();
    expect(
      tester.widget<TextField>(exchange).controller!.text,
      'K1AB',
      reason: 'the default exchange never accepts a dot',
    );

    harness.pushContestType(_DotFriendlyContestType());
    await tester.pump();

    await tester.enterText(exchange, 'K1.AB');
    await tester.pump();
    expect(
      tester.widget<TextField>(exchange).controller!.text,
      'K1.AB',
      reason: 'a contest that allows a dot must keep it',
    );
    expect(tester.takeException(), isNull);
  });
}

/// Presses Space (via the input handler) and checks the caret walks between the
/// two editable fields and back.
Future<void> _expectSpaceSwitches(WidgetTester tester, _Harness harness) async {
  final call = find.byKey(const Key('call-field'));
  final exchange = find.byKey(const Key('received-exchange-field'));

  // Nothing is focused yet: the switch is a documented no-op.
  harness.inputHandler.onSwitchCallsignAndExchange();
  await tester.pump();
  await tester.pump();
  expect(tester.widget<TextField>(call).focusNode!.hasFocus, isFalse);
  expect(tester.widget<TextField>(exchange).focusNode!.hasFocus, isFalse);

  await tester.tap(call);
  await tester.pump();
  expect(tester.widget<TextField>(call).focusNode!.hasFocus, isTrue);

  harness.inputHandler.onSwitchCallsignAndExchange();
  for (var i = 0; i < 3; i++) {
    await tester.pump();
  }
  expect(tester.widget<TextField>(exchange).focusNode!.hasFocus, isTrue);

  harness.inputHandler.onSwitchCallsignAndExchange();
  for (var i = 0; i < 3; i++) {
    await tester.pump();
  }
  expect(tester.widget<TextField>(call).focusNode!.hasFocus, isTrue);
  expect(tester.takeException(), isNull);
}

class _DotFriendlyContestType implements ContestType {
  @override
  RegExp get allowExchangeRegex => RegExp('[A-Za-z0-9/.]');

  @override
  ExchangeManager get exchangeManager => throw UnimplementedError();

  @override
  ScoreCalculator get scoreCalculator => throw UnimplementedError();

  @override
  String buildMyExchange(int qsoNumber) => '59 001';

  @override
  String formatExchangeForAudio(String exchange) => exchange;
}

/// Boots straight into the ready state so the console sees the same settings
/// and session gates a running app has.
class _ReadyAppBootNotifier extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}

class _Harness {
  new({
    required this.manager,
    required this.running,
    required this.inputHandler,
    required this.settings,
  });

  static Future<_Harness> create({
    SingleCallRunState? state,
    TrainingDifficulty difficulty = TrainingDifficulty.beginner,
  }) async {
    final settings = await createTestSettings();
    final dataManager = buildTestDataManager(settings);
    final manager = _ConsoleManager(contestDataManager: dataManager);
    return _Harness(
      manager: manager,
      running: _FakeRunningManager(state: state, difficulty: difficulty),
      inputHandler: dataManager.inputHandler,
      settings: settings,
    );
  }

  final _ConsoleManager manager;
  final _FakeRunningManager running;
  final ContestInputHandler inputHandler;
  final AppSettings settings;

  Future<void> pump(WidgetTester tester, {bool startRunning = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    manager.contestRunningManager = running;

    await pumpScopedApp(
      tester,
      const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 668, child: QsoConsole()),
        ),
      ),
      overrides: [
        appBootProvider.overrideWith(() => _ReadyAppBootNotifier(settings)),
        appDatabaseProvider.overrideWithValue(neverOpenedDatabase),
        dxccManagerProvider.overrideWithValue(
          DxccManager(database: neverOpenedDatabase),
        ),
        contestManagerProvider.overrideWithValue(manager),
        contestInputHandlerProvider.overrideWithValue(inputHandler),
        qsoRecordListProvider.overrideWith(
          () => FakeQsoRecordListNotifier(const []),
        ),
      ],
    );
    await tester.pump();
    // The running session arrives through the broadcast stream.
    if (startRunning) manager.pushRunning(true);
    await tester.pump();
    await tester.pump();
  }

  void pushRunning(bool value) => manager.pushRunning(value);

  void pushContestType(ContestType type) => manager.pushContestType(type);

  Future<void> tearDown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    manager.dispose();
  }
}

class _ConsoleManager extends ContestManager {
  new({required super.contestDataManager});

  final _running = StreamController<bool>.broadcast();
  final _contestTypes = StreamController<ContestType>.broadcast();
  final _phases = StreamController<ContestSessionPhase>.broadcast();
  bool _isRunning = false;
  ContestSessionPhase _phase = ContestSessionPhase.idle;

  @override
  Stream<bool> get isContestRunningStream => _running.stream;

  @override
  Stream<ContestType> get contestTypeStream => _contestTypes.stream;

  @override
  ContestSessionPhase get sessionPhase => _phase;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  @override
  bool get isContestRunning => _isRunning;

  void pushRunning(bool value) {
    _isRunning = value;
    _running.add(value);
    _phase = value ? ContestSessionPhase.running : ContestSessionPhase.idle;
    _phases.add(_phase);
  }

  void pushContestType(ContestType type) => _contestTypes.add(type);

  @override
  void dispose() {
    unawaited(_running.close());
    unawaited(_contestTypes.close());
    unawaited(_phases.close());
  }
}

class _FakeRunningManager
    with WidgetsBindingObserver
    implements ContestRunningManager {
  new({
    SingleCallRunState? state,
    this.difficulty = TrainingDifficulty.beginner,
  }) : _state =
           state ??
           WaitingCallCopy(
             copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
           );

  final SingleCallRunState _state;

  @override
  final String runId = 'test-run';

  @override
  ContestRunSpec get spec => ContestRunSpec(
    runId: runId,
    mode: TrainingMode.run,
    difficulty: difficulty,
    seed: 0,
  );

  @override
  ContestEngineDeps get deps => throw UnimplementedError();

  @override
  ContestRunCallbacks get callbacks => throw UnimplementedError();

  @override
  AppLifecyclePort get lifecycle => throw UnimplementedError();

  @override
  final TrainingDifficulty difficulty;

  @override
  SingleCallRunState get currentState => _state;

  @override
  Stream<SingleCallRunState> get stateStream =>
      const Stream<SingleCallRunState>.empty();

  @override
  Stream<OperationEvent> get ignoredShortcutStream =>
      const Stream<OperationEvent>.empty();

  @override
  ContestOperationEventHandler get contestOperationEventHandler =>
      _operationHandler;

  @override
  ScoreManager get scoreManager => throw UnimplementedError();

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  void stop() {}

  final _operationHandler = _FakeOperationHandler();
}

class _FakeOperationHandler implements ContestOperationEventHandler {
  final List<OperationEvent> events = <OperationEvent>[];

  @override
  ContestOperationContext get context => throw UnimplementedError();

  @override
  ContestInputHandler get input => throw UnimplementedError();

  @override
  List<QsoEffect>? Function(QsoCommand command) get onDispatch =>
      throw UnimplementedError();

  @override
  Future<bool> handleOperationEvent(OperationEvent event) async {
    events.add(event);
    return true;
  }

  @override
  Future<void> dispatch(QsoCommand command) async {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  void dispose() {}
}
