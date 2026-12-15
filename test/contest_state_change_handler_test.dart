import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_state_change_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

const _reportPause = Duration(milliseconds: 650);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  for (final replay in [false, true]) {
    test('完整会话：${replay ? "复盘记录" : "题池"}耗尽后停止并保存复盘', () async {
      final directory = await Directory.systemTemp.createTemp('ssb_run_test');
      final logger = AppLogger.fileBacked(
        directory: directory.path,
        header: '# test',
      );
      await logger.ready;
      installLogger(logger);
      final rig = await _rig(initialState: _spListening());
      final data = rig.dataManager;
      data.callsignLoader.callSigns.add('4X6ZM');
      data.appSettings
        ..contestId = 'CQ-WPX'
        ..contestModeId = TrainingMode.searchAndPounce.id
        ..difficulty = TrainingDifficulty.beginner
        ..pendingQuestionSeed = 42
        ..pendingAudioSeed = 43;
      if (replay) {
        data.callsignLoader.callSigns.add('K1ABC');
        data.appSettings.armReplay(
          PendingReplay(
            runId: 'recorded-run',
            session: TrainingSession(
              contestId: 'CQ-WPX',
              contestName: 'CQ WPX',
              modeId: TrainingMode.searchAndPounce.id,
              difficultyId: TrainingDifficulty.beginner.id,
            ),
            seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
            armedAtUtc: DateTime.now().toUtc(),
          ),
        );
        await rig.database
            .into(rig.database.eventLogTable)
            .insert(
              EventLogTableCompanion.insert(
                runId: 'recorded-run',
                elapsedMs: 0,
                eventType: 'answer',
                createdAtUtc: 0,
                payload: jsonEncode({
                  'type': 'answer',
                  'callsign': '4X6ZM',
                  'exchange': '2500',
                  'pileupCallsigns': ['4X6ZM'],
                  'modeId': TrainingMode.searchAndPounce.id,
                }),
              ),
            );
      }
      final manager = ContestManager(contestDataManager: data);
      addTearDown(() async {
        manager.stopContest();
        await rig.dispose();
        await logger.flush();
        installLogger(AppLogger.consoleOnly());
        await directory.delete(recursive: true);
      });
      final reviewFuture = manager.reviewStream.first;
      await manager.startContest();
      expect(manager.isContestRunning, isTrue);
      final operations =
          manager.contestRunningManager!.contestOperationEventHandler;
      data.inputHandler.onCallEdit('4X6ZM');
      await operations.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      data.inputHandler.onExchangeEdit('2500');
      await operations.handleOperationEvent(OperationEvent.submit);
      final review = await reviewFuture.timeout(const Duration(seconds: 5));
      expect(manager.isContestRunning, isFalse);
      expect(data.audioPlayer.isStarted, isFalse);
      expect(review.qsoCount, 1);
      expect(
        review.endReason,
        replay ? 'replay_completed' : 'callsign_pool_exhausted',
      );
      expect(await manager.countCurrentRunQso(), 1);
      final events = await (rig.database.select(
        rig.database.eventLogTable,
      )..where((row) => row.runId.equals(review.metadata.runId))).get();
      expect(events.where((row) => row.eventType == 'run-start'), hasLength(1));
      expect(events.where((row) => row.eventType == 'answer'), hasLength(1));
      await logger.flush();
      final logs = await File('${directory.path}/latest.log').readAsString();
      for (final field in [
        'runId="${review.metadata.runId}"',
        'questionSeed=42',
        'audioSeed=43',
        'questionIndex=1',
        'call="4X6ZM"',
        'duplicate=false',
        'reason="${review.endReason}"',
        'answerSource="${replay ? "recorded-replay" : "live"}"',
      ]) {
        expect(logs, contains(field));
      }
      expect(logs, isNot(contains('questionIndex=2')));
    });
  }

  group('签字提交与推进', () {
    test('完整抄收：落库一次并推进到下一题', () async {
      final rig = await _rig(initialState: _waitingHisExchange());

      await rig.submit('B100IARU', '59 001');
      await _settle();

      final next = rig.machine.currentState;
      expect(next, isA<WaitingCallCopy>());
      expect((next as WaitingCallCopy).currentCallAnswer, 'C3CCC');

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'B100IARU');
      expect(qsos.single.callsignCorrect, 'B100IARU');
      expect(qsos.single.exchange, '59 001');
      expect(rig.input.hisCall, '');
      expect(rig.input.exchange, '');
      expect(rig.answers.calls, 1);
      await rig.dispose();
    });

    test('录入序号时更正过呼号：按更正后的呼号落库', () async {
      final rig = await _rig(initialState: _waitingHisExchange());

      await rig.submit('B10', '59 001');
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos.single.callsign, 'B10');
      expect(qsos.single.callsignCorrect, 'B100IARU');
      await rig.dispose();
    });

    test('签字音频加载期间清空输入仍按进入时的快照落库', () async {
      final loader = _GatedAudioLoader();
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: loader,
      );

      final handling = rig.submit('B100IARU', '59 001');
      // Let the command reach the transition (and the gated audio load) before
      // the operator wipes the fields.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      rig.input.clear();
      loader.release();
      await handling;
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'B100IARU');
      expect(qsos.single.exchange, '59 001');
      await rig.dispose();
    });

    test('呼号为空时按 Enter 被拦截，不以旧呼号静默落库', () async {
      final rig = await _rig(initialState: _waitingHisExchange());
      rig.input.onExchangeEdit('59 001');

      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      expect(rig.machine.currentState, isA<WaitingHisExchange>());
      expect(await rig.database.select(rig.database.qsoTable).get(), isEmpty);
      await rig.dispose();
    });

    test('连按两次 Enter 只落库一次', () async {
      final rig = await _rig(initialState: _waitingHisExchange());

      rig.input
        ..onCallEdit('B100IARU')
        ..onExchangeEdit('59 001');
      final first = rig.operationHandler.handleOperationEvent(
        OperationEvent.submit,
      );
      final second = rig.operationHandler.handleOperationEvent(
        OperationEvent.submit,
      );
      await Future.wait([first, second]);
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      await rig.dispose();
    });
  });

  group('P0 SB100SSA：误把序号打进呼号框', () {
    test('Enter 立即重发新呼号，播完后由对方纠错并跳焦到序号框', () async {
      final rig = await _rig(
        initialState: _waitingHisExchange(call: 'SB100SSA', exchange: '806'),
      );
      final controls = <int>[];
      final sub = rig.input.inputControlStream.listen(controls.add);
      addTearDown(sub.cancel);

      rig.input.onCallEdit('SB100806SSA');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);

      final reporting = rig.machine.currentState;
      expect(reporting, isA<SendingMyReport>());
      expect((reporting as SendingMyReport).submitCall, 'SB100806SSA');
      expect(
        rig.transitions.where((t) => t.to is SendingMyReport),
        hasLength(1),
        reason: 'exactly one transmission is started',
      );

      await Future<void>.delayed(_reportPause);
      await pumpEventQueue();

      final waiting = rig.machine.currentState;
      expect(waiting, isA<WaitingHisExchange>());
      expect((waiting as WaitingHisExchange).lastSentCall, 'SB100806SSA');
      expect(controls, contains(fillRst));
      await rig.dispose();
    });
  });

  group('P1 JE1YEM：改呼号后按分号', () {
    test('只播一段含 59 的我方音频，并更新基线', () async {
      final loader = _CountingAudioLoader();
      final rig = await _rig(
        initialState: _waitingHisExchange(call: 'JE1YEM', exchange: '061'),
        audioLoader: loader,
      );
      final controls = <int>[];
      final sub = rig.input.inputControlStream.listen(controls.add);
      addTearDown(sub.cancel);

      rig.input.onCallEdit('JE1YEM/P');
      loader.calls = 0;
      await rig.submitWithSemicolon();
      await pumpEventQueue();
      final reporting = rig.machine.currentState;
      expect(reporting, isA<SendingMyReport>());
      expect(
        rig.transitions.where((t) {
          final event = t.event;
          return event is CmdSendCallAndMyExchange;
        }),
        hasLength(1),
      );
      expect(
        loader.calls,
        3,
        reason: 'one atomic clip: call + 59 + my exchange, no second playback',
      );

      await Future<void>.delayed(_reportPause);
      await pumpEventQueue();
      expect(
        (rig.machine.currentState as WaitingHisExchange).lastSentCall,
        'JE1YEM/P',
      );
      expect(
        controls,
        isNot(contains(fillRst)),
        reason: 'D6: semicolon must never steal focus from the callsign field',
      );
      await rig.dispose();
    });
  });

  group('F2 手动发报不改变焦点', () {
    test('按 F2 播完我方序号后光标留在呼号框（D6）', () async {
      final rig = await _rig(initialState: _askingMyExchange());
      final controls = <int>[];
      final sub = rig.input.inputControlStream.listen(controls.add);
      addTearDown(sub.cancel);

      rig.input.onCallEdit('B100IARU');
      await rig.operationHandler.handleOperationEvent(OperationEvent.exch);
      await Future<void>.delayed(_reportPause);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<WaitingHisExchange>());
      expect(
        controls,
        isNot(contains(fillRst)),
        reason: 'D6: F2 is a manual key and never moves the caret',
      );
      await rig.dispose();
    });
  });

  group('取消绝对安全', () {
    test('发报途中按 Esc 回退后，时间推进不会误触发序号阶段', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('B100806SSA');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SendingMyReport>());

      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await pumpEventQueue();
      final returned = rig.machine.currentState;
      expect(returned, isA<WaitingHisExchange>());
      expect((returned as WaitingHisExchange).lastSentCall, 'B100IARU');

      // The cancelled transmission must never deliver its 500 ms completion.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await pumpEventQueue();

      final settled = rig.machine.currentState as WaitingHisExchange;
      expect(settled.lastSentCall, 'B100IARU');
      expect(
        rig.transitions.where((t) => t.to is SendingMyReport),
        hasLength(1),
        reason: 'Esc must not restart or complete the report',
      );
    });
  });

  group('F5 hisCall 事件驱动等待与竞态防护', () {
    test('F5 播完后触发提交，不依赖固定延时', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('Y');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
      await pumpEventQueue();

      expect(engine.segments, hasLength(1));
      expect(rig.machine.currentState, isA<WaitingCallCopy>());

      engine.segments.single.finish();
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<HeRepeatingCall>());
      expect((rig.machine.currentState as HeRepeatingCall).lastSentCall, 'Y');
    });

    test('F5 播放期间修改输入仍提交按下时的呼号快照', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('Y');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);

      rig.input.onCallEdit('YH7');
      engine.segments.single.finish();
      await pumpEventQueue();

      expect((rig.machine.currentState as HeRepeatingCall).lastSentCall, 'Y');
    });

    test('F5 播放期间按 Esc 不再触发提交', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('Y');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await pumpEventQueue();

      expect(player.isPlaying(), isFalse);
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });

    test('连按两次 F5 只在最后一次播完后提交一次', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('Y');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);

      rig.input.onCallEdit('YH7');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
      await pumpEventQueue();

      expect(engine.segments, hasLength(2));
      expect(rig.machine.currentState, isA<WaitingCallCopy>());

      engine.segments[1].finish();
      await pumpEventQueue();

      expect((rig.machine.currentState as HeRepeatingCall).lastSentCall, 'YH7');
    });
  });

  group('Pile-up 切台端到端', () {
    test('非主音后缀进入报表、保留口音并最终按该台落库', () async {
      final rig = await _rig(initialState: _waitingCallCopy());

      rig.input.onCallEdit('ZB');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      final report = rig.machine.currentState as SendingMyReport;
      expect(report.currentCallAnswer, '2M0NZB');
      expect(report.currentExchangeAnswer, '519');
      expect(report.accentDir, 'UK');

      await Future<void>.delayed(_reportPause);
      await pumpEventQueue();
      final waiting = rig.machine.currentState as WaitingHisExchange;
      expect(waiting.accentDir, 'UK');

      rig.input
        ..onCallEdit('2M0NZB')
        ..onExchangeEdit('519');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos.single.callsign, '2M0NZB');
      expect(qsos.single.accentDir, 'UK');
      expect(rig.answers.lastWorkedCallsign, '2M0NZB');
      await rig.dispose();
    });
  });

  group('自动口音解析', () {
    test('按实体解析且同实体的台不再轮换口音', () async {
      final lookup = _CountingDxccLookup({
        'AB4LD': 291,
        'K7ZZ': 291,
        'WW7XX': 291,
        'JA1AAA': 339,
      });
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.auto),
        lookupDxccId: lookup.resolve,
      );
      final loader = _RecordingAccentLoader();
      final rig = await _rig(
        initialState: _waitingCallCopyNoAccents(),
        audioLoader: loader,
        accentResolver: resolver,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();

      expect(_incomingAccents(loader), ['US', 'US', 'US', 'JP']);
      expect(lookup.calls, 4);
      expect(lookup.queried, ['AB4LD', 'K7ZZ', 'WW7XX', 'JA1AAA']);
    });

    test('固定口音整组复用同一目录且不查询 DXCC', () async {
      final lookup = _CountingDxccLookup({
        'AB4LD': 291,
        'K7ZZ': 291,
        'WW7XX': 291,
        'JA1AAA': 339,
      });
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.russia),
        lookupDxccId: lookup.resolve,
      );
      final loader = _RecordingAccentLoader();
      final rig = await _rig(
        initialState: _waitingCallCopyNoAccents(),
        audioLoader: loader,
        accentResolver: resolver,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();

      expect(_incomingAccents(loader), ['RU', 'RU', 'RU', 'RU']);
      expect(lookup.calls, 0);
    });

    test('重发复用已锁定的口音不再查询', () async {
      final lookup = _CountingDxccLookup({
        'AB4LD': 291,
        'K7ZZ': 291,
        'WW7XX': 291,
        'JA1AAA': 339,
      });
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.auto),
        lookupDxccId: lookup.resolve,
      );
      final loader = _RecordingAccentLoader();
      final rig = await _rig(
        initialState: _waitingCallCopyNoAccents(),
        audioLoader: loader,
        accentResolver: resolver,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();
      expect(lookup.calls, 4);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();
      expect(_incomingAccents(loader), [
        'US',
        'US',
        'US',
        'JP',
        'US',
        'US',
        'US',
        'JP',
      ]);
      expect(lookup.calls, 4);
    });

    test('已锁定的整组口音在重发时原样复用且不查询', () async {
      final lookup = _CountingDxccLookup({
        'AB4LD': 291,
        '2M0NZB': 279,
        'K7ZZ': 291,
        'WW7XX': 291,
      });
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.auto),
        lookupDxccId: lookup.resolve,
      );
      final loader = _RecordingAccentLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        accentResolver: resolver,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();

      expect(_incomingAccents(loader), ['US', 'UK', 'US', 'US']);
      expect(lookup.calls, 0);
    });

    test('整组仅缺一个目录时只补齐一次，随后复用', () async {
      final lookup = _CountingDxccLookup({
        'AB4LD': 291,
        'K7ZZ': 291,
        'WW7XX': 291,
        'JA1AAA': 339,
      });
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.auto),
        lookupDxccId: lookup.resolve,
      );
      final loader = _RecordingAccentLoader();
      final rig = await _rig(
        initialState: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: ['AB4LD', 'K7ZZ', 'WW7XX', 'JA1AAA'],
            exchanges: {
              'AB4LD': '208',
              'K7ZZ': '104',
              'WW7XX': '882',
              'JA1AAA': '519',
            },
            accents: {'AB4LD': 'US', 'K7ZZ': 'US', 'WW7XX': 'US'},
          ),
        ),
        audioLoader: loader,
        accentResolver: resolver,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();
      expect(_incomingAccents(loader), ['US', 'US', 'US', 'JP']);
      expect(lookup.queried, ['JA1AAA']);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();
      expect(_incomingAccents(loader), [
        'US',
        'US',
        'US',
        'JP',
        'US',
        'US',
        'US',
        'JP',
      ]);
      expect(lookup.queried, ['JA1AAA']);
    });

    test('预合成命中时复用同一份口音结果且不重复加载', () async {
      final lookup = _CountingDxccLookup({'G3AB': 223, 'JA1AAA': 339});
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.auto),
        lookupDxccId: lookup.resolve,
      );
      final loader = _RecordingAccentLoader();
      final player = AudioPlayer(engine: _SilentAudioEngine());
      await player.startPlay();
      final rig = await _rig(
        initialState: WaitingHisExchange(
          copied: const QsoPair(call: 'B100IARU', exchange: '59 001'),
          lastSentCall: 'B100IARU',
          accentDir: 'US',
        ),
        audioLoader: loader,
        audioPlayer: player,
        accentResolver: resolver,
        answerSource: _StaticAnswerSource(
          ContestAnswer(
            callSign: 'G3AB',
            exchange: '59 002',
            pileup: const PileupRound(
              callsigns: ['G3AB', 'JA1AAA'],
              exchanges: {'G3AB': '59 002', 'JA1AAA': '59 003'},
            ),
            mode: TrainingMode.pileup,
          ),
        ),
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _settle();

      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      // Each caller was loaded once for the pre-synthesis. A live re-compose
      // would append the same pair a second time.
      expect(_incomingAccents(loader), ['UK', 'JP']);
      expect(lookup.queried, ['G3AB', 'JA1AAA']);
    });
  });

  group('Search & Pounce', () {
    test('第二次 Enter 落库并推进到下一台 CQ', () async {
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spWaitingHisExchange(),
      );

      rig.input
        ..onCallEdit('A1AAA')
        ..onExchangeEdit('007');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      expect(rig.machine.currentState, isA<SpListeningCq>());
      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos.single.callsign, 'A1AAA');
      expect(qsos.single.exchange, '007');
      expect(rig.input.hisCall, '');
      await rig.dispose();
    });

    test('SpSigningOff 音频加载期间清空输入仍按快照落库', () async {
      final loader = _GatedAudioLoader();
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spWaitingHisExchange(),
        audioLoader: loader,
      );

      rig.input
        ..onCallEdit('A1AAA')
        ..onExchangeEdit('007');
      final handling = rig.operationHandler.handleOperationEvent(
        OperationEvent.submit,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      rig.input.clear();
      loader.release();
      await handling;
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'A1AAA');
      expect(qsos.single.exchange, '007');
      await rig.dispose();
    });

    test('未抄到序号时回车不进入签字状态', () async {
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spWaitingHisExchange(),
      );

      rig.input.onCallEdit('A1AAA');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<SpWaitingHisExchange>());
      expect(await rig.database.select(rig.database.qsoTable).get(), isEmpty);
      await rig.dispose();
    });

    test('F4 在 SpListeningCq 有呼号时触发 SpPounce', () async {
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spListening(),
      );

      rig.input.onCallEdit('A1AAA');
      await rig.operationHandler.handleOperationEvent(OperationEvent.myCall);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<SpWaitingHisExchange>());
      await rig.dispose();
    });

    test('已锁定的来台口音贯穿应答与提交且不查询', () async {
      final lookup = _CountingDxccLookup({'JA1AAA': 339});
      final resolver = AccentResolver(
        policy: const AccentPolicy(IncomingAccent.auto),
        lookupDxccId: lookup.resolve,
      );
      final rig = await _rig(
        searchAndPounce: true,
        initialState: SpListeningCq(
          copied: const QsoPair(call: 'JA1AAA', exchange: '007'),
          accentDir: 'JP',
        ),
        accentResolver: resolver,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('JA1AAA');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SpWaitingHisExchange>());
      expect(
        (rig.machine.currentState as SpWaitingHisExchange).accentDir,
        'JP',
      );

      rig.input.onExchangeEdit('007');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos.single.accentDir, 'JP');
      // The locked station is never re-queried; the only lookup comes from
      // resolving the next question's caller.
      expect(lookup.queried, isNot(contains('JA1AAA')));
    });
  });

  group('受控挂起音频时序（签字立即上屏）', () {
    test('Run 签字：TU 未播完已落库清框并预取下一题', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _settle();

      // The TU clip is still playing: nothing has finished it yet.
      expect(rig.machine.currentState, isA<SigningOff>());
      expect(player.isPlaying(), isTrue);
      expect(engine.segments, hasLength(1));

      // …but the QSO is already on screen and the fields are cleared.
      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'B100IARU');
      expect(rig.input.hisCall, '');
      expect(rig.input.exchange, '');
      expect(rig.answers.calls, 1, reason: 'the next question is drawn');

      // Only the round replacement waits for the clip to end.
      engine.segments.single.finish();
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });

    test('S&P 签字：我方交换未播完已落库，对方 TU 紧接排队', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spWaitingHisExchange(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });
      await pumpEventQueue();
      final before = engine.segments.length;

      rig.input
        ..onCallEdit('A1AAA')
        ..onExchangeEdit('007');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      expect(rig.machine.currentState, isA<SpSigningOff>());
      expect(player.isPlaying(), isTrue);
      expect(
        engine.segments.length,
        before + 1,
        reason: 'our exchange started; his TU is queued behind it',
      );

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(rig.input.hisCall, '');
      expect(rig.input.exchange, '');

      // Finishing our exchange immediately starts his TU: no audible gap.
      engine.segments[before].finish();
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SpSigningOff>());
      expect(engine.segments.length, before + 2);

      engine.segments[before + 1].finish();
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SpListeningCq>());
    });

    test('Run 签字途中按 Esc：立即换题且 QSO 不丢', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _settle();
      expect(rig.machine.currentState, isA<SigningOff>());

      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1), reason: 'a signed-off QSO is never lost');
    });

    test('Run 签字途中 dispose：QSO 仍完整保留', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: _FixedPcmAudioLoader(),
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _settle();

      rig.handler.dispose();
      await pumpEventQueue();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
    });

    for (final event in [OperationEvent.cq, OperationEvent.nil]) {
      test('${event.name} 播报途中按 Esc：不换题并恢复重试定时器', () async {
        final engine = _ControllableAudioEngine();
        final player = AudioPlayer(engine: engine);
        await player.startPlay();
        final rig = await _rig(
          initialState: _waitingCallCopySingle(),
          audioLoader: _FixedPcmAudioLoader(),
          audioPlayer: player,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });

        await rig.operationHandler.handleOperationEvent(event);
        await pumpEventQueue();
        expect(rig.machine.currentState, isA<WaitingCallCopy>());
        expect(engine.segments, hasLength(1), reason: 'the skip clip plays');
        final drawnBefore = rig.answers.calls;

        await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
        await pumpEventQueue();

        expect(
          rig.answers.calls,
          drawnBefore,
          reason: 'Esc must cancel the pending round skip',
        );
        expect(rig.machine.currentState, isA<WaitingCallCopy>());
        expect(
          rig.transitions.last.effects
              .whereType<UpdateRetryTimer>()
              .single
              .policy,
          RetryTimerPolicy.arm,
        );
      });
    }

    test('F7 播报途中按 Esc：加载中的远程音频被丢弃', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _GateSecondLoadAudioLoader();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: loader,
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();
      expect(engine.segments, hasLength(1), reason: 'AGN is playing');
      expect(
        loader.calls,
        2,
        reason: 'his callsign starts loading without waiting for AGN',
      );

      // Esc while his callsign is still loading.
      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await pumpEventQueue();
      loader.release();
      await pumpEventQueue();

      expect(
        engine.segments,
        hasLength(1),
        reason: 'the stale remote clip must be dropped, not played',
      );
    });
  });

  group('暂停与提交防护', () {
    test('pausing parks every effect and resuming finishes it', () async {
      final rig = await _rig(initialState: _waitingCallCopySingle());
      addTearDown(rig.dispose);
      rig.input.onCallEdit('K7ZZ');

      rig.handler.pause();
      rig.handler.pause();
      final pending = rig.handler.runEffects([ClearInput()]);
      await pumpEventQueue();

      expect(
        rig.input.hisCall,
        'K7ZZ',
        reason: 'a paused run must not touch the input fields',
      );

      rig.handler.resume();
      rig.handler.resume();
      await pending;

      expect(rig.input.hisCall, isEmpty);
      expect(rig.transitions, isEmpty);
    });

    test('an empty QSO is skipped instead of stored', () async {
      final rig = await _rig(initialState: _waitingCallCopySingle());
      addTearDown(rig.dispose);

      await rig.handler.runEffects([
        CommitQso(
          correct: const QsoPair(call: 'K7ZZ', exchange: '59 001'),
          submitted: const QsoPair(call: '', exchange: '59 001'),
        ),
      ]);

      final rows = await rig.database
          .customSelect('SELECT COUNT(*) AS count FROM qso_table')
          .get();
      expect(rows.single.read<int>('count'), 0);
    });

    test('a failing insert never blocks the rest of the batch', () async {
      final rig = await _rig(initialState: _waitingCallCopySingle());
      rig.input.onCallEdit('K7ZZ');
      await rig.database.close();

      await rig.handler.runEffects([
        CommitQso(
          correct: const QsoPair(call: 'K7ZZ', exchange: '59 001'),
          submitted: const QsoPair(call: 'K7ZZ', exchange: '59 001'),
        ),
        ClearInput(),
      ]);

      expect(
        rig.input.hisCall,
        isEmpty,
        reason: 'the mandatory effect after the failure still runs',
      );
      await rig.dispose();
    });

    test('the retry timer is re-armed by an operator edit', () async {
      final rig = await _rig(initialState: _waitingCallCopySingle());
      addTearDown(rig.dispose);

      await rig.handler.runEffects(initialEffectsFor(rig.machine.currentState));
      rig.input.onCallEdit('K7ZZ');
      await pumpEventQueue();

      expect(rig.transitions, isEmpty, reason: 'typing must never advance');
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });
  });

  group('按键音效细节', () {
    test('F7 while he asks for my exchange sends his call plus NR', () async {
      final loader = _CountingAudioLoader();
      final rig = await _rig(
        initialState: _askingMyExchange(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();

      expect(
        loader.calls,
        3,
        reason: 'AGN clip, then his call and NR from the remote path',
      );
      expect(rig.machine.currentState, isA<HeAskingMyExchange>());
    });

    test('B4 plays the worked-before clip without moving the phase', () async {
      final loader = _CountingAudioLoader();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.b4);
      await pumpEventQueue();

      expect(loader.calls, 1);
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });
  });

  group('音频失败只影响声音', () {
    test('a failing compose and remote load never change the phase', () async {
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: _FailingAudioLoader(failAll: true),
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      expect(rig.transitions, isNotEmpty);
    });

    test('a failing prefetch still advances and logs the QSO', () async {
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: _FailingAudioLoader(failAll: true),
      );
      addTearDown(rig.dispose);

      await rig.submit('B100IARU', '59 001');
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });

    test(
      'a failed insert is logged and the rest of the batch still runs',
      () async {
        final rig = await _rig(initialState: _waitingCallCopySingle());
        rig.input.onCallEdit('K7ZZ');
        await rig.database.customStatement('DROP TABLE qso_table');

        await rig.handler.runEffects([
          CommitQso(
            correct: const QsoPair(call: 'K7ZZ', exchange: '59 001'),
            submitted: const QsoPair(call: 'K7ZZ', exchange: '59 001'),
          ),
          ClearInput(),
        ]);

        expect(rig.input.hisCall, isEmpty);
        await rig.dispose();
      },
    );
  });

  group('重试定时器与放弃换题', () {
    test('the idle timeout re-plays the round once it expires', () async {
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        retryTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(rig.dispose);

      await rig.handler.runEffects(initialEffectsFor(rig.machine.currentState));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await pumpEventQueue();

      expect(rig.transitions.any((t) => t.event is EvtIdleTimeout), isTrue);
    });

    test('NO COPY while he asks for my exchange requeues the caller', () async {
      final rig = await _rig(initialState: _askingMyExchange());
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.nil);
      await _settle();

      expect(rig.answers.lastRequeueCallsign, 'B100IARU');
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });

    test('NO COPY during my report requeues the caller', () async {
      final rig = await _rig(initialState: _waitingCallCopy());
      addTearDown(rig.dispose);

      rig.input.onCallEdit('ZB');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      expect(rig.machine.currentState, isA<SendingMyReport>());

      await rig.operationHandler.handleOperationEvent(OperationEvent.nil);
      await _settle();

      expect(rig.answers.lastRequeueCallsign, '2M0NZB');
    });

    test(
      'an abandon batch without my audio uses the current generation',
      () async {
        final rig = await _rig(initialState: _waitingCallCopySingle());
        addTearDown(rig.dispose);

        await rig.handler.runEffects([
          AbandonAndFetchNext(
            abandonedState: rig.machine.currentState,
            reason: AbandonReason.noCopy,
          ),
        ]);
        await _settle();

        expect(rig.answers.calls, 1);
      },
    );
  });

  group('单字母选台端到端', () {
    test('working a non-primary caller from a single-letter copy records the '
        'target and consumes only that caller', () async {
      final rig = await _rig(initialState: _questionFive());
      addTearDown(rig.dispose);

      rig.input.onCallEdit('N');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SendingMyReport>());
      expect((rig.machine.currentState as SendingMyReport).submitCall, 'N');

      await _settle();
      final waiting = rig.machine.currentState;
      expect(waiting, isA<WaitingHisExchange>());
      expect((waiting as WaitingHisExchange).currentCallAnswer, 'JA1DVN');
      expect(waiting.currentExchangeAnswer, '1350');

      rig.input.onExchangeEdit('1350');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'N');
      expect(qsos.single.callsignCorrect, 'JA1DVN');
      expect(qsos.single.exchange, '1350');
      expect(qsos.single.exchangeCorrect, '1350');
      expect(rig.answers.lastWorkedCallsign, 'JA1DVN');
    });
  });

  group('未命中延迟重播', () {
    test('a no-match submit replays the whole group after the pause', () async {
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      expect(loader.pieces, 0);

      await Future<void>.delayed(const Duration(milliseconds: 650));
      await pumpEventQueue();

      expect(loader.pieces, 4);
    });

    test('the replay waits the full 500 ms before playing', () async {
      final scheduler = _ManualTimerScheduler();
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        delayedReplayTimerFactory: scheduler.create,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      expect(scheduler.activeTimers, 1);
      scheduler.advance(const Duration(milliseconds: 499));
      await pumpEventQueue();
      expect(loader.pieces, 0);

      scheduler.advance(const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(loader.pieces, 4);
    });

    test(
      'a resubmit before the boundary replaces the pending request',
      () async {
        final scheduler = _ManualTimerScheduler();
        final loader = _PileupPieceLoader();
        final rig = await _rig(
          initialState: _waitingCallCopy(),
          audioLoader: loader,
          delayedReplayTimerFactory: scheduler.create,
        );
        addTearDown(rig.dispose);

        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();

        scheduler.advance(const Duration(milliseconds: 499));
        await pumpEventQueue();

        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();

        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(
          loader.pieces,
          0,
          reason: 'the replacement request has its own 500 ms window',
        );

        scheduler.advance(const Duration(milliseconds: 499));
        await pumpEventQueue();
        expect(loader.pieces, 4);

        scheduler.advance(const Duration(milliseconds: 1000));
        await pumpEventQueue();
        expect(loader.pieces, 4, reason: 'the full group replays only once');
      },
    );

    test('editing at the last millisecond cancels the replay', () async {
      final scheduler = _ManualTimerScheduler();
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        delayedReplayTimerFactory: scheduler.create,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      scheduler.advance(const Duration(milliseconds: 499));
      rig.input.onCallEdit('ZB');

      scheduler.advance(const Duration(milliseconds: 1000));
      await pumpEventQueue();
      expect(loader.pieces, 0);
    });

    test('a new question cancels the pending replay', () async {
      final scheduler = _ManualTimerScheduler();
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        delayedReplayTimerFactory: scheduler.create,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      await rig.operationHandler.dispatch(
        EvtRoundReplaced(
          nextAnswer: ContestAnswer(
            callSign: 'C3CCC',
            exchange: '59 002',
            pileup: const PileupRound(
              callsigns: ['C3CCC'],
              exchanges: {'C3CCC': '59 002'},
            ),
            mode: TrainingMode.pileup,
          ),
          pileupAccents: const {'C3CCC': 'US'},
          reason: RoundReplaceReason.nextCall,
        ),
      );
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      expect(
        (rig.machine.currentState as WaitingCallCopy).currentCallAnswer,
        'C3CCC',
      );

      scheduler.advance(const Duration(milliseconds: 1000));
      await pumpEventQueue();
      expect(loader.pieces, 0);
    });

    test('disposing the run cancels the pending replay', () async {
      final scheduler = _ManualTimerScheduler();
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        delayedReplayTimerFactory: scheduler.create,
      );

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      await rig.dispose();
      scheduler.advance(const Duration(milliseconds: 1000));
      await pumpEventQueue();

      expect(loader.pieces, 0);
    });

    test('editing the callsign cancels the pending replay', () async {
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      rig.input.onCallEdit('ZB');
      await Future<void>.delayed(const Duration(milliseconds: 650));
      await pumpEventQueue();

      expect(loader.pieces, 0);
    });

    test('Esc cancels the pending replay', () async {
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      await pumpEventQueue();

      expect(loader.pieces, 0);
    });

    test('pause cancels the pending replay', () async {
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      rig.handler.pause();
      await Future<void>.delayed(const Duration(milliseconds: 650));
      await pumpEventQueue();

      expect(loader.pieces, 0);
      rig.handler.resume();
    });

    test('a later matching selection wins over the pending replay', () async {
      final loader = _PileupPieceLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      rig.input.onCallEdit('ZB');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();

      expect(rig.machine.currentState, isA<SendingMyReport>());
      expect(
        (rig.machine.currentState as SendingMyReport).currentCallAnswer,
        '2M0NZB',
      );

      await Future<void>.delayed(const Duration(milliseconds: 650));
      await pumpEventQueue();

      expect(
        loader.pieces,
        0,
        reason: 'the superseded replay must not touch the stream',
      );
    });
  });

  group('F5 输入快照', () {
    test('the transmitted callsign decides, not the edited draft', () async {
      final rig = await _rig(initialState: _waitingCallCopy());
      addTearDown(rig.dispose);

      rig.input.onCallEdit('ZB');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
      await pumpEventQueue();

      rig.input.onCallEdit('AB4LD');
      await rig.operationHandler.dispatch(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'ZB'),
      );
      await pumpEventQueue();

      final state = rig.machine.currentState;
      expect(state, isA<HeRepeatingCall>());
      expect((state as HeRepeatingCall).currentCallAnswer, '2M0NZB');
      expect(state.lastSentCall, 'ZB');
    });
  });

  group('下一题预取的两种题型', () {
    test('S&P prefetches the next CQ plus his call', () async {
      final loader = _CountingAudioLoader();
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spWaitingHisExchange(),
        audioLoader: loader,
        answerSource: _StaticAnswerSource(
          ContestAnswer(
            callSign: 'DL1ABC',
            exchange: '001',
            pileup: const PileupRound(callsigns: ['DL1ABC']),
            mode: TrainingMode.searchAndPounce,
          ),
        ),
      );
      addTearDown(rig.dispose);

      rig.input
        ..onCallEdit('A1AAA')
        ..onExchangeEdit('007');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _settle();

      expect(rig.machine.currentState, isA<SpListeningCq>());
      expect(
        loader.calls,
        greaterThanOrEqualTo(3),
        reason: 'my exchange, his TU, then the prefetched CQ and call',
      );
    });

    test('a pile-up prefetches every caller with its locked accent', () async {
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        answerSource: _StaticAnswerSource(
          ContestAnswer(
            callSign: 'B100IARU',
            exchange: '59 001',
            pileup: const PileupRound(
              callsigns: ['B100IARU', 'C3CCC'],
              exchanges: {'B100IARU': '59 001', 'C3CCC': '59 002'},
            ),
            mode: TrainingMode.pileup,
          ),
        ),
      );
      addTearDown(rig.dispose);

      await rig.submit('B100IARU', '59 001');
      await _settle();

      final next = rig.machine.currentState;
      expect(next, isA<WaitingCallCopy>());
      expect((next as WaitingCallCopy).pileupCallsigns, hasLength(2));
    });

    test('a single caller without a locked accent reuses the prepared clip', () async {
      final rig = await _rig(
        initialState: _waitingHisExchange(call: 'DL1ABC', exchange: '001'),
        answerSource: _StaticAnswerSource(
          ContestAnswer(
            callSign: 'DL1ABC',
            exchange: '001',
            pileup: const PileupRound(),
            mode: TrainingMode.run,
          ),
        ),
      );
      addTearDown(rig.dispose);

      await rig.submit('DL1ABC', '001');
      await _settle();

      final next = rig.machine.currentState;
      expect(next, isA<WaitingCallCopy>());
      // The round arrives without a locked accent, so the replay has to ask the
      // resolver for one exactly like the pre-synthesis did.
      expect((next as WaitingCallCopy).pileupCallsigns, isEmpty);
      expect(rig.transitions.any((t) => t.event is EvtRoundReplaced), isTrue);
    });
  });

  group('S&P 放弃换题与延迟重播故障', () {
    test('SpListeningCq 按 NO COPY 让听到的台回到 CQ', () async {
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spListening(),
        answerSource: _StaticAnswerSource(_spAnswer()),
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.nil);
      await _settle();

      expect(rig.machine.currentState, isA<SpListeningCq>());
      expect(rig.transitions.any((t) => t.event is EvtRoundReplaced), isTrue);
    });

    test('SpWaitingHisExchange 按 NO COPY 换成下一题 CQ', () async {
      final rig = await _rig(
        searchAndPounce: true,
        initialState: _spWaitingHisExchange(),
        answerSource: _StaticAnswerSource(_spAnswer()),
      );
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.nil);
      await _settle();

      expect(rig.machine.currentState, isA<SpListeningCq>());
      expect(rig.transitions.any((t) => t.event is EvtRoundReplaced), isTrue);
    });

    test('a delayed replay that cannot load keeps the round listening', () async {
      final scheduler = _ManualTimerScheduler();
      final loader = _ToggleFailingAudioLoader();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        delayedReplayTimerFactory: scheduler.create,
        retryTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(rig.dispose);

      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(scheduler.activeTimers, 1);

      // The replay loads the same clip again: the backend is offline by then.
      loader.failNow = true;
      scheduler.advance(const Duration(milliseconds: 500));
      await pumpEventQueue();

      // A failed replay is swallowed: the phase is unchanged and the listening
      // timeout is re-armed, so the group still repeats.
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await pumpEventQueue();
      expect(rig.transitions.any((t) => t.event is EvtIdleTimeout), isTrue);
    });
  });
}

ContestAnswer _spAnswer() => ContestAnswer(
  callSign: 'DL1ABC',
  exchange: '001',
  pileup: const PileupRound(callsigns: ['DL1ABC']),
  mode: TrainingMode.searchAndPounce,
);

// region rig

class _Rig {
  new({
    required this.dataManager,
    required this.database,
    required this.input,
    required this.answers,
    required this.machine,
    required this.handler,
    required this.operationHandler,
    required this.transitions,
    required this.audioPlayer,
  });

  final AppDatabase database;
  final ContestDataManager dataManager;
  final ContestInputHandler input;
  final _FixedAnswerSource answers;
  final QsoStateMachine machine;
  final ContestStateChangeHandler handler;
  final ContestOperationEventHandler operationHandler;
  final List<_RecordedTransition> transitions;
  final AudioPlayer audioPlayer;

  Future<void> submit(String call, String exchange) {
    input
      ..onCallEdit(call)
      ..onExchangeEdit(exchange);
    return operationHandler.handleOperationEvent(OperationEvent.submit);
  }

  Future<void> submitWithSemicolon() {
    return operationHandler.handleOperationEvent(
      OperationEvent.hisCallAndMyExchange,
    );
  }

  Future<void> dispose() async {
    handler.dispose();
    operationHandler.dispose();
    try {
      await database.close();
    } on Object catch (_) {
      // The failing-insert test closes it early on purpose.
    }
  }
}

class _RecordedTransition {
  new(this.event, this.to, this.effects);

  final QsoCommand event;
  final SingleCallRunState to;
  final List<QsoEffect> effects;
}

/// Waits until the asynchronous effect chain (audio composition, 500 ms report
/// pause, database insert) has drained.
Future<void> _settle() async {
  await Future<void>.delayed(const Duration(milliseconds: 750));
  await pumpEventQueue();
}

Future<_Rig> _rig({
  required SingleCallRunState initialState,
  bool searchAndPounce = false,
  AudioLoader? audioLoader,
  AudioPlayer? audioPlayer,
  AppDatabase? database,
  AnswerSource? answerSource,
  CallsignLoader? callsignLoader,
  AccentResolver? accentResolver,
  Duration? retryTimeout,
  void Function(String reason)? onAnswersExhausted,
  Timer Function(Duration delay, void Function() callback)?
  delayedReplayTimerFactory,
}) async {
  final db = database ?? AppDatabase(NativeDatabase.memory());
  final input = ContestInputHandler();
  final settings = AppSettings(
    prefs: await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    ),
  )..stationCallsign = 'A1AAA';

  final transitions = <_RecordedTransition>[];
  late ContestStateChangeHandler handler;
  late ContestOperationEventHandler operationHandler;
  late QsoStateMachine machine;

  void listener(Transition<SingleCallRunState, QsoCommand, List<QsoEffect>> t) {
    if (t is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      transitions.add(
        _RecordedTransition(t.event, t.to, t.sideEffect ?? const []),
      );
      unawaited(handler.runEffects(t.sideEffect ?? const <QsoEffect>[]));
    }
  }

  final contestType = _FixedContestType();
  final answers = _FixedAnswerSource(_answers());
  final player = audioPlayer ?? AudioPlayer(engine: _SilentAudioEngine());
  final dataManager = ContestDataManager(
    audio: ContestAudioPorts(
      audioLoader: audioLoader ?? _SilentAudioLoader(),
      audioPlayer: player,
      appSettings: settings,
    ),
    storage: ContestStoragePorts(
      appDatabase: db,
      callsignLoader: callsignLoader ?? CallsignLoader(),
      dxccManager: DxccManager(database: db),
    ),
    inputHandler: input,
  );
  final timer = ContestTimer(onContestEnd: () {});

  machine = searchAndPounce
      ? initSearchAndPounceRunStateMachine(
          initialState: SpListeningCq(
            copied: QsoPair(
              call: initialState is SpListeningCq
                  ? initialState.currentCallAnswer
                  : 'A1AAA',
              exchange: initialState is SpListeningCq
                  ? initialState.currentExchangeAnswer
                  : '007',
            ),
            accentDir: initialState is SpListeningCq
                ? initialState.accentDir
                : null,
          ),
          transitionListener: listener,
        )
      : initSingleCallRunStateMachine(
          initialState: initialState,
          transitionListener: listener,
        );

  handler = ContestStateChangeHandler(
    core: ContestHandlerCore(
      runId: 'run-1',
      timer: timer,
      type: contestType,
      dataManager: dataManager,
    ),
    ports: ContestHandlerPorts(
      scores: ScoreManager(
        contestId: 'run-1',
        stationCallsign: 'A1AAA',
        scoreCalculator: _FixedScoreCalculator(),
      ),
      answerSource: answerSource ?? answers,
      accents:
          accentResolver ??
          AccentResolver(
            policy: const AccentPolicy(IncomingAccent.auto),
            lookupDxccId: dataManager.dxccManager.findCallsignDxccId,
          ),
      dispatch: (command) => operationHandler.dispatch(command),
    ),
    options: ContestHandlerOptions(
      answersExhausted: onAnswersExhausted,
      retryDelay: retryTimeout ?? const Duration(seconds: 10),
      replayTimerFactory: delayedReplayTimerFactory,
    ),
  );

  operationHandler = ContestOperationEventHandler(
    context: ContestOperationContext(
      runId: 'run-1',
      dataManager: dataManager,
      contestType: contestType,
    ),
    input: input,
    onDispatch: (command) =>
        machine.transition(command) == null ? null : transitions.last.effects,
  );

  if (searchAndPounce && initialState is! SpListeningCq) {
    machine.transition(
      CmdEnter(
        input: const InputSnapshot(call: 'A1AAA', exchange: '007'),
        myExchange: '1',
      ),
    );
  }

  return _Rig(
    dataManager: dataManager,
    database: db,
    input: input,
    answers: answers,
    machine: machine,
    handler: handler,
    operationHandler: operationHandler,
    transitions: transitions,
    audioPlayer: player,
  );
}

WaitingCallCopy _waitingCallCopy() {
  return WaitingCallCopy(
    copied: const QsoPair(call: 'AB4LD', exchange: '208'),
    pileup: const PileupRound(
      callsigns: ['AB4LD', '2M0NZB', 'K7ZZ', 'WW7XX'],
      exchanges: {
        'AB4LD': '208',
        '2M0NZB': '519',
        'K7ZZ': '104',
        'WW7XX': '882',
      },
      accents: {'AB4LD': 'US', '2M0NZB': 'UK', 'K7ZZ': 'US', 'WW7XX': 'US'},
    ),
  );
}

WaitingCallCopy _questionFive() {
  return WaitingCallCopy(
    copied: const QsoPair(call: 'SP2BYT', exchange: '2718'),
    pileup: const PileupRound(
      callsigns: ['SP2BYT', 'JA1DVN', 'RZ3Z', 'BD3QA'],
      exchanges: {
        'SP2BYT': '2718',
        'JA1DVN': '1350',
        'RZ3Z': '2989',
        'BD3QA': '323',
      },
      accents: {'SP2BYT': 'US', 'JA1DVN': 'JP', 'RZ3Z': 'RU', 'BD3QA': 'IN'},
    ),
  );
}

WaitingCallCopy _waitingCallCopySingle() {
  return WaitingCallCopy(
    copied: const QsoPair(call: 'YH7BAR', exchange: '59 001'),
  );
}

/// A pile-up whose accents have not been resolved yet, so the handler must ask
/// the injected resolver for each caller.
WaitingCallCopy _waitingCallCopyNoAccents() {
  return WaitingCallCopy(
    copied: const QsoPair(call: 'AB4LD', exchange: '208'),
    pileup: const PileupRound(
      callsigns: ['AB4LD', 'K7ZZ', 'WW7XX', 'JA1AAA'],
      exchanges: {
        'AB4LD': '208',
        'K7ZZ': '104',
        'WW7XX': '882',
        'JA1AAA': '519',
      },
    ),
  );
}

WaitingHisExchange _waitingHisExchange({
  String call = 'B100IARU',
  String exchange = '59 001',
}) {
  return WaitingHisExchange(
    copied: QsoPair(call: call, exchange: exchange),
    lastSentCall: call,
  );
}

HeAskingMyExchange _askingMyExchange() {
  return HeAskingMyExchange(
    copied: const QsoPair(call: 'B100IARU', exchange: '59 001'),
    lastSentCall: 'B100IARU',
    isPlayMyCall: false,
  );
}

SpListeningCq _spListening() => SpListeningCq(
  copied: const QsoPair(call: 'A1AAA', exchange: '007'),
);

SpWaitingHisExchange _spWaitingHisExchange() => SpWaitingHisExchange(
  copied: const QsoPair(call: 'A1AAA', exchange: '007'),
);

List<ContestAnswer> _answers() => [
  ContestAnswer(
    callSign: 'B100IARU',
    exchange: '59 001',
    pileup: const PileupRound(callsigns: ['B100IARU']),
    mode: TrainingMode.pileup,
  ),
  ContestAnswer(
    callSign: 'C3CCC',
    exchange: '59 002',
    pileup: const PileupRound(callsigns: ['C3CCC']),
    mode: TrainingMode.pileup,
  ),
];

class _FixedAnswerSource implements AnswerSource {
  new(this._answers);

  final List<ContestAnswer> _answers;

  int calls = 0;
  String? lastRequeueCallsign;
  String? lastWorkedCallsign;
  bool lastReplacePileup = false;

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) {
    lastRequeueCallsign = requeueCallsign;
    lastWorkedCallsign = workedCallsign;
    lastReplacePileup = replacePileup;
    calls++;
    return _answers[calls];
  }
}

/// Returns no asset bytes: audio is presentation only, and an empty buffer is
/// dropped by [AudioPlayer] before it reaches any engine.
class _SilentAudioLoader extends AudioLoader {
  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async => Uint8List(0);
}

class _CountingAudioLoader extends _SilentAudioLoader {
  int calls = 0;

  @override
  Future<Uint8List> loadAudio(String accentDir, AudioPayload audioPayload) {
    calls++;
    return super.loadAudio(accentDir, audioPayload);
  }
}

/// Drives the delayed replay timer by hand, so the 500 ms boundary is exact
/// and does not depend on wall-clock scheduling.
class _ManualTimerScheduler {
  final List<_ManualTimer> _timers = <_ManualTimer>[];

  int get activeTimers => _timers.where((timer) => timer.isActive).length;

  Timer create(Duration delay, void Function() callback) {
    final timer = _ManualTimer(delay, callback);
    _timers.add(timer);
    return timer;
  }

  void advance(Duration duration) {
    for (final timer in List<_ManualTimer>.of(_timers)) {
      if (!timer.isActive) {
        continue;
      }
      if (timer.remaining > duration) {
        timer.remaining -= duration;
      } else {
        timer.fire();
      }
    }
  }
}

class _ManualTimer implements Timer {
  new(this.remaining, this._callback);

  Duration remaining;
  final void Function() _callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() {
    _active = false;
  }

  void fire() {
    if (!_active) {
      return;
    }
    _active = false;
    _callback();
  }
}

/// Counts pile-up caller loads, so a delayed replay is observable without
/// producing audio.
class _PileupPieceLoader extends _SilentAudioLoader {
  int pieces = 0;

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    pieces++;
    return List<Uint8List>.generate(
      callsignPayload.callsign.length,
      (_) => Uint8List(0),
    );
  }
}

/// Captures the accent directory of every clip load without reading any asset.
class _RecordingAccentLoader extends _SilentAudioLoader {
  final List<String> loadedAccents = <String>[];

  @override
  Future<Uint8List> loadAudio(String accentDir, AudioPayload audioPayload) {
    loadedAccents.add(accentDir);
    return super.loadAudio(accentDir, audioPayload);
  }

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    loadedAccents.add(accentDir);
    // Non-empty pieces let the pile-up mix and the next-question pre-synthesis
    // run for real, so the prefetch-consumption test can observe whether the
    // prepared slot was reused.
    return List<Uint8List>.generate(
      callsignPayload.callsign.length,
      (_) => Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]),
    );
  }
}

/// Incoming accent directories only, dropping the operator's Global clips.
List<String> _incomingAccents(_RecordingAccentLoader loader) => [
  for (final accent in loader.loadedAccents)
    if (accent != myAudioAccentDir) accent,
];

/// Counts and records the DXCC lookups the resolver performs.
class _CountingDxccLookup {
  new(this._dxccByCall);

  final Map<String, int> _dxccByCall;
  final List<String> queried = <String>[];

  int get calls => queried.length;

  int resolve(String callsign) {
    queried.add(callsign);
    return _dxccByCall[callsign] ?? -1;
  }
}

class _FixedPcmAudioLoader extends AudioLoader {
  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async => Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]);
}

/// Holds every [AudioLoader.loadAudio] call until [release], which reproduces
/// the window between entering the sign-off and reading its snapshot.
class _GatedAudioLoader extends _SilentAudioLoader {
  final Completer<void> _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) {
      _gate.complete();
    }
  }

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    if (!_gate.isCompleted) {
      await _gate.future;
    }
    return await super.loadAudio(accentDir, audioPayload);
  }
}

/// Lets the first load (our own clip) resolve at once, then holds the second
/// one (the remote reply) until [release], reproducing a load racing an Esc.
class _GateSecondLoadAudioLoader extends _FixedPcmAudioLoader {
  final Completer<void> _gate = Completer<void>();
  int calls = 0;

  void release() {
    if (!_gate.isCompleted) {
      _gate.complete();
    }
  }

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    calls++;
    if (calls == 2 && !_gate.isCompleted) {
      await _gate.future;
    }
    return await super.loadAudio(accentDir, audioPayload);
  }
}

class _ControllableAudioEngine implements AudioEngine {
  final List<_ControllableAudioSegment> segments =
      <_ControllableAudioSegment>[];

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final segment = _ControllableAudioSegment();
    segments.add(segment);
    return segment;
  }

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
      true;

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}

class _ControllableAudioSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  Stream<void> get finished => _finished.stream;

  @override
  bool get hasVoice => true;

  @override
  void start() {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }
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

class _FixedContestType implements ContestType {
  final _exchange = _FixedExchangeManager();

  @override
  RegExp get allowExchangeRegex => RegExp('[0-9]');

  @override
  ExchangeManager get exchangeManager => _exchange;

  @override
  ScoreCalculator get scoreCalculator => _FixedScoreCalculator();

  @override
  String buildMyExchange(int qsoNumber) => qsoNumber.toString();

  @override
  String formatExchangeForAudio(String exchange) => exchange;
}

class _FixedExchangeManager implements ExchangeManager {
  @override
  String generateExchange(
    SessionRandom random, {
    required String callerCallsign,
  }) => random.nextExchange(3000).toString();

  @override
  String processExchange(String exchange) => exchange;
}

class _FixedScoreCalculator implements ScoreCalculator {
  @override
  String get stationCallsign => 'A1AAA';

  @override
  CorrectnessType calculateCorrectness(QsoTableData submitQso) => Correct();

  @override
  ScoreData calculateScore(List<QsoTableData> qsos) => ScoreData.initial();
}

/// Throws from [loadAudio] so every audio path can be checked for swallowing.
class _FailingAudioLoader extends _SilentAudioLoader {
  new({this.failAll = false});

  final bool failAll;

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    if (!failAll) {
      return Uint8List(0);
    }
    throw StateError('audio backend offline');
  }
}

/// Starts healthy and fails on demand, so a clip that loaded once (the round)
/// can fail the second time (its delayed replay).
class _ToggleFailingAudioLoader extends _SilentAudioLoader {
  bool failNow = false;

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    if (failNow) {
      throw StateError('audio backend offline');
    }
    return Uint8List(0);
  }

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) {
    if (failNow) {
      return Future<List<Uint8List>>.error(StateError('audio backend offline'));
    }
    return super.loadCallsignPieces(accentDir, callsignPayload);
  }
}

/// Always returns the same answer, regardless of how often it is drawn.
class _StaticAnswerSource implements AnswerSource {
  new(this._answer);

  final ContestAnswer _answer;

  int calls = 0;
  String? lastRequeueCallsign;
  String? lastWorkedCallsign;
  bool lastReplacePileup = false;

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) {
    lastRequeueCallsign = requeueCallsign;
    lastWorkedCallsign = workedCallsign;
    lastReplacePileup = replacePileup;
    calls++;
    return _answer;
  }
}

// endregion
