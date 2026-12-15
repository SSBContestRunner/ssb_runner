import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_random.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late ContestInputHandler input;
  late _Harness harness;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    database = AppDatabase(NativeDatabase.memory());
    input = ContestInputHandler()
      ..onCallEdit('K7ZZ')
      ..onExchangeEdit('59 001');
    harness = _Harness(
      database: database,
      input: input,
      appSettings: AppSettings(
        prefs: await SharedPreferencesWithCache.create(
          cacheOptions: const SharedPreferencesWithCacheOptions(),
        ),
      ),
    );
  });

  tearDown(() async {
    harness.handler.dispose();
    await database.close();
  });

  test('every key maps to the command its phase expects', () async {
    await harness.handler.handleOperationEvent(OperationEvent.cq);
    await harness.handler.handleOperationEvent(OperationEvent.nil);
    await harness.handler.handleOperationEvent(OperationEvent.agn);
    await harness.handler.handleOperationEvent(OperationEvent.tu);
    await harness.handler.handleOperationEvent(OperationEvent.myCall);
    await harness.handler.handleOperationEvent(OperationEvent.hisCall);
    await harness.handler.handleOperationEvent(OperationEvent.b4);
    await harness.handler.handleOperationEvent(OperationEvent.exch);
    await harness.handler.handleOperationEvent(OperationEvent.submit);
    await harness.handler.handleOperationEvent(
      OperationEvent.hisCallAndMyExchange,
    );
    await harness.handler.handleOperationEvent(OperationEvent.cancel);
    await harness.handler.handleOperationEvent(OperationEvent.wipe);

    expect(harness.commands.map((command) => command.runtimeType), [
      CmdCq,
      CmdNoCopy,
      CmdAgain,
      CmdSendTu,
      CmdSendMyCall,
      CmdSendHisCall,
      CmdWorkedBefore,
      CmdSendMyExchange,
      CmdEnter,
      CmdSendCallAndMyExchange,
      CmdCancel,
      CmdWipe,
    ]);
    expect((harness.commands[3] as CmdSendTu).myExchange, 'serial-1');
    expect((harness.commands[7] as CmdSendMyExchange).myExchange, 'serial-1');
    expect((harness.commands[8] as CmdEnter).input.call, 'K7ZZ');
    expect((harness.commands[8] as CmdEnter).input.exchange, '59 001');
    expect(
      (harness.commands[9] as CmdSendCallAndMyExchange).myExchange,
      'serial-1',
    );
    expect((harness.commands[5] as CmdSendHisCall).input.call, 'K7ZZ');
  });

  test(
    'the transmitted exchange counts the QSOs already logged in the run',
    () async {
      await database
          .into(database.qsoTable)
          .insert(
            QsoTableCompanion.insert(
              utcInSeconds: 1,
              runId: 'run-1',
              stationCallsign: 'A1AAA',
              callsign: 'K1ABC',
              callsignCorrect: 'K1ABC',
              exchange: '1',
              exchangeCorrect: '1',
            ),
          );

      await harness.handler.handleOperationEvent(OperationEvent.tu);

      expect((harness.commands.single as CmdSendTu).myExchange, 'serial-2');
    },
  );

  test('a paused run consumes keys without changing any state', () async {
    harness.handler.pause();
    harness.handler.pause();

    final handled = await harness.handler.handleOperationEvent(
      OperationEvent.submit,
    );

    expect(handled, isTrue, reason: 'a frozen key must never look ignored');
    expect(harness.commands, isEmpty);

    harness.handler.resume();
    harness.handler.resume();

    expect(
      await harness.handler.handleOperationEvent(OperationEvent.submit),
      isTrue,
    );
    expect(harness.commands, hasLength(1));
  });

  test('a disposed run consumes keys without dispatching', () async {
    harness.handler
      ..dispose()
      ..dispose();

    final handled = await harness.handler.handleOperationEvent(
      OperationEvent.wipe,
    );

    expect(handled, isTrue);
    expect(harness.commands, isEmpty);
  });

  test('an ignored shortcut is reported as not handled', () async {
    harness.ignoredOperations.add(OperationEvent.exch);

    final handled = await harness.handler.handleOperationEvent(
      OperationEvent.exch,
    );

    expect(handled, isFalse);
    expect(harness.commands.single, isA<CmdSendMyExchange>());
  });

  test(
    'a failing transition surfaces to the caller and keeps the queue alive',
    () async {
      harness.failure = StateError('machine blew up');

      await expectLater(
        harness.handler.handleOperationEvent(OperationEvent.cq),
        throwsA(isA<StateError>()),
      );

      harness.failure = null;
      expect(
        await harness.handler.handleOperationEvent(OperationEvent.nil),
        isTrue,
      );
      expect(harness.commands.single, isA<CmdNoCopy>());
    },
  );

  test(
    'each accepted submit dispatches one CmdEnter; two quick keys make two',
    () async {
      final keyboard = KeyEventHandler();
      final subscription = keyboard.operationEventStream.listen(
        harness.handler.handleOperationEvent,
      );
      addTearDown(subscription.cancel);

      keyboard
        ..onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.enter,
            physicalKey: PhysicalKeyboardKey.enter,
            timeStamp: Duration.zero,
          ),
        )
        ..onKeyEvent(
          const KeyRepeatEvent(
            logicalKey: LogicalKeyboardKey.enter,
            physicalKey: PhysicalKeyboardKey.enter,
            timeStamp: Duration.zero,
          ),
        )
        ..onKeyEvent(
          const KeyUpEvent(
            logicalKey: LogicalKeyboardKey.enter,
            physicalKey: PhysicalKeyboardKey.enter,
            timeStamp: Duration.zero,
          ),
        );
      await pumpEventQueue();
      expect(harness.commands.whereType<CmdEnter>(), hasLength(1));

      // A second independent press (numpad Enter) produces a second command.
      keyboard
        ..onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.numpadEnter,
            physicalKey: PhysicalKeyboardKey.numpadEnter,
            timeStamp: Duration.zero,
          ),
        )
        ..onKeyEvent(
          const KeyUpEvent(
            logicalKey: LogicalKeyboardKey.numpadEnter,
            physicalKey: PhysicalKeyboardKey.numpadEnter,
            timeStamp: Duration.zero,
          ),
        );
      await pumpEventQueue();
      expect(harness.commands.whereType<CmdEnter>(), hasLength(2));
      HardwareKeyboard.instance.clearState();
    },
  );

  test('an internal completion event goes through the same queue', () async {
    await harness.handler.dispatch(
      CmdSendTu(
        input: const InputSnapshot(call: 'K7ZZ', exchange: '59 001'),
        myExchange: '1',
      ),
    );

    expect(harness.commands.single, isA<CmdSendTu>());
  });
}

/// Minimal input plumbing around the handler under test.
class _Harness {
  new({
    required AppDatabase database,
    required ContestInputHandler input,
    required AppSettings appSettings,
  }) {
    handler = ContestOperationEventHandler(
      context: ContestOperationContext(
        runId: 'run-1',
        dataManager: ContestDataManager(
          audio: ContestAudioPorts(
            audioLoader: AudioLoader(),
            audioPlayer: AudioPlayer(engine: _SilentAudioEngine()),
            appSettings: appSettings,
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
        if (failure != null) throw failure!;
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
  StateError? failure;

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

class _SilentAudioEngine implements AudioEngine {
  @override
  bool get isInitialized => false;

  @override
  AudioSegment? createSegment(Uint8List pcm) => null;

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => false;

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      false;

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}
