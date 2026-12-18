import 'dart:async';

import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_run_keyboard.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_random.dart';

KeyDownEvent _down(LogicalKeyboardKey key) => KeyDownEvent(
  timeStamp: Duration.zero,
  physicalKey: PhysicalKeyboardKey.f5,
  logicalKey: key,
);

KeyUpEvent _up(LogicalKeyboardKey key) => KeyUpEvent(
  timeStamp: Duration.zero,
  physicalKey: PhysicalKeyboardKey.f5,
  logicalKey: key,
);

class _FakeLifecycle implements AppLifecyclePort {
  void Function(AppLifecyclePhase phase)? onPhase;
  RawKeyHandler? onKey;
  bool detached = false;

  @override
  void attach({
    required void Function(AppLifecyclePhase phase) onPhase,
    required RawKeyHandler onKey,
  }) {
    this.onPhase = onPhase;
    this.onKey = onKey;
  }

  @override
  void detach() => detached = true;
}

class _Harness {
  new({
    required AppDatabase database,
    required ContestInputHandler input,
    required AppSettings settings,
  }) {
    handler = ContestOperationEventHandler(
      context: ContestOperationContext(
        runId: 'run-1',
        dataManager: ContestDataManager(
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
          inputHandler: input,
        ),
        contestType: _FakeContestType(),
      ),
      input: input,
      onDispatch: (command) {
        commands.add(command);
        return [
          if (ignoredOperations.contains(_operationOf(command)))
            NotifyIgnoredShortcut(_operationOf(command)),
        ];
      },
    );
  }

  final List<QsoCommand> commands = [];
  final Set<OperationEvent> ignoredOperations = {};
  late final ContestOperationEventHandler handler;

  static OperationEvent _operationOf(QsoCommand command) => switch (command) {
    CmdSendMyExchange() => OperationEvent.exch,
    _ => OperationEvent.submit,
  };
}

class _FakeContestType implements ContestType {
  final _exchange = _FakeExchangeManager();

  @override
  RegExp get allowExchangeRegex => RegExp('[0-9]');

  @override
  ExchangeManager get exchangeManager => _exchange;

  @override
  ScoreCalculator get scoreCalculator => _FakeScoreCalculator();

  @override
  String buildMyExchange(int qsoNumber) => 'serial-$qsoNumber';

  @override
  String formatExchangeForAudio(String exchange) => exchange;
}

class _FakeExchangeManager implements ExchangeManager {
  @override
  String generateExchange(
    SessionRandom random, {
    required String callerCallsign,
  }) => random.nextExchange(3000).toString();

  @override
  String processExchange(String exchange) => exchange;
}

class _FakeScoreCalculator implements ScoreCalculator {
  @override
  String get stationCallsign => 'A1AAA';

  @override
  CorrectnessType calculateCorrectness(QsoTableData submitQso) => Correct();

  @override
  ScoreData calculateScore(List<QsoTableData> qsos) => ScoreData.initial();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late ContestInputHandler input;
  late _FakeLifecycle lifecycle;
  late _Harness harness;
  late ContestRunKeyboard keyboard;
  late bool paused;
  late List<OperationEvent> ignored;
  late List<int> inputControls;
  late StreamSubscription<OperationEvent> ignoredSub;
  late StreamSubscription<int> inputSub;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    database = AppDatabase(NativeDatabase.memory());
    input = ContestInputHandler();
    final settings = AppSettings(
      prefs: await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      ),
    );
    lifecycle = _FakeLifecycle();
    harness = _Harness(database: database, input: input, settings: settings);
    paused = false;
    keyboard = ContestRunKeyboard(
      ports: ContestKeyboardPorts(
        operations: harness.handler,
        input: input,
        lifecycle: lifecycle,
        appSettings: settings,
      ),
      isPaused: () => paused,
    );
    ignored = [];
    inputControls = [];
    ignoredSub = keyboard.ignoredShortcuts.listen(ignored.add);
    inputSub = input.inputControlStream.listen(inputControls.add);
    keyboard
      ..attach()
      ..listen();
  });

  tearDown(() async {
    await ignoredSub.cancel();
    await inputSub.cancel();
    keyboard.dispose();
    harness.handler.dispose();
    await database.close();
  });

  test('attach forwards window lifecycle callbacks to the key handler', () {
    expect(lifecycle.onKey, isNotNull);
    expect(lifecycle.onPhase, isNotNull);
    expect(lifecycle.onKey!(_down(LogicalKeyboardKey.f5)), isTrue);
  });

  test('a handled shortcut never publishes an ignored hint', () async {
    lifecycle.onKey!(_down(LogicalKeyboardKey.f5));
    await pumpEventQueue();
    lifecycle.onKey!(_up(LogicalKeyboardKey.f5));

    expect(harness.commands.single, isA<CmdSendHisCall>());
    expect(ignored, isEmpty);
  });

  test(
    'a shortcut the phase has nothing to do with is published once',
    () async {
      harness.ignoredOperations.add(OperationEvent.submit);
      lifecycle.onKey!(_down(LogicalKeyboardKey.f5));
      await pumpEventQueue();
      lifecycle.onKey!(_up(LogicalKeyboardKey.f5));

      expect(ignored, [OperationEvent.hisCall]);
    },
  );

  test('Space is left to the console widget instead of the machine', () async {
    final handled = lifecycle.onKey!(_down(LogicalKeyboardKey.space));
    await pumpEventQueue();

    expect(handled, isFalse);
    expect(inputControls, isEmpty);
    expect(harness.commands, isEmpty);
  });

  test(
    'Enter during IME composition is not consumed by keyboard routing',
    () async {
      final unregister = input.registerQsoComposingQuery(() => true);
      addTearDown(unregister);

      final handled = lifecycle.onKey!(_down(LogicalKeyboardKey.enter));
      await pumpEventQueue();

      expect(handled, isFalse);
      expect(harness.commands, isEmpty);
    },
  );

  test('leaving the foreground drops a held function key', () async {
    lifecycle.onKey!(_down(LogicalKeyboardKey.f5));
    await pumpEventQueue();
    // The latch swallows the auto-repeat while the key stays down.
    lifecycle.onKey!(_down(LogicalKeyboardKey.f5));
    await pumpEventQueue();
    expect(harness.commands, hasLength(1));

    lifecycle.onPhase!(AppLifecyclePhase.inactive);
    lifecycle.onKey!(_down(LogicalKeyboardKey.f5));
    await pumpEventQueue();

    expect(
      harness.commands,
      hasLength(2),
      reason: 'the key-up was lost with the window, so the latch must reset',
    );
  });

  test('returning to the foreground keeps dispatching keys', () async {
    lifecycle.onPhase!(AppLifecyclePhase.resumed);

    expect(lifecycle.onKey!(_down(LogicalKeyboardKey.f1)), isTrue);
    await pumpEventQueue();
    expect(harness.commands.single, isA<CmdCq>());
  });

  test('dispose detaches from the window and closes the hint stream', () async {
    keyboard.dispose();
    await pumpEventQueue();

    expect(lifecycle.detached, isTrue);
    expect(await keyboard.ignoredShortcuts.isEmpty, isTrue);
  });
}
