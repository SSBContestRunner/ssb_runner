import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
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
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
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
        ..contestDuration = 10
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
      await rig.settle(reason: 'sign-off effects to advance to the next round');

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
      await rig.settle(reason: 'corrected sign-off effects to finish');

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
      await _bounded(loader.started, 'sign-off audio load to start');
      rig.input.clear();
      loader.release();
      await handling;
      await rig.settle(reason: 'sign-off effects after the gated load');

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
      await rig.settle(reason: 'reply playback for the empty call');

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
      await rig.settle(reason: 'the accepted submit effects to finish');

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

      final waitingForExchange = rig.nextState<WaitingHisExchange>(
        reason: 'report completion to wait for his exchange',
      );
      rig.input.onCallEdit('SB100806SSA');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await rig.waitForPostReportTimer();

      final reporting = rig.machine.currentState;
      expect(reporting, isA<SendingMyReport>());
      expect((reporting as SendingMyReport).submitCall, 'SB100806SSA');
      expect(
        rig.transitions.where((t) => t.to is SendingMyReport),
        hasLength(1),
        reason: 'exactly one transmission is started',
      );

      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(
        rig.machine.currentState,
        isA<SendingMyReport>(),
        reason: 'the report pause must not finish before 500 ms',
      );
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await waitingForExchange;
      await rig.settle(reason: 'report completion focus and reply effects');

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

      final waitingForExchange = rig.nextState<WaitingHisExchange>(
        reason: 'semicolon report completion to wait for his exchange',
      );
      rig.input.onCallEdit('JE1YEM/P');
      loader.calls = 0;
      await rig.submitWithSemicolon();
      await rig.waitForPostReportTimer();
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

      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await waitingForExchange;
      await rig.settle(reason: 'semicolon report completion effects');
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

      final waitingForExchange = rig.nextState<WaitingHisExchange>(
        reason: 'F2 report completion to wait for his exchange',
      );
      rig.input.onCallEdit('B100IARU');
      await rig.operationHandler.handleOperationEvent(OperationEvent.exch);
      await rig.waitForPostReportTimer();
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await waitingForExchange;
      await rig.settle(reason: 'F2 report completion reply effects');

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

      // Let our report clip finish so the 500 ms pause is actually armed.
      engine.segments.single.finish();
      await rig.waitForPostReportTimer();

      final cancelled = rig.nextState<WaitingHisExchange>(
        reason: 'Esc to return to waiting for his exchange',
      );
      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await cancelled;
      await pumpEventQueue();
      final returned = rig.machine.currentState;
      expect(returned, isA<WaitingHisExchange>());
      expect((returned as WaitingHisExchange).lastSentCall, 'B100IARU');
      final transitionCount = rig.transitions.length;

      // The cancelled transmission must never deliver its 500 ms completion.
      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<WaitingHisExchange>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await rig.advancePostReport(const Duration(milliseconds: 300));

      final settled = rig.machine.currentState as WaitingHisExchange;
      expect(settled.lastSentCall, 'B100IARU');
      expect(
        rig.transitions.length,
        transitionCount,
        reason: 'Esc must not restart or complete the report',
      );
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

      final waitingForExchange = rig.nextState<WaitingHisExchange>(
        reason: 'pile-up report completion to wait for his exchange',
      );
      rig.input.onCallEdit('ZB');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      final report = rig.machine.currentState as SendingMyReport;
      expect(report.currentCallAnswer, '2M0NZB');
      expect(report.currentExchangeAnswer, '519');
      expect(report.accentDir, 'UK');

      await rig.waitForPostReportTimer();
      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await waitingForExchange;
      await rig.settle(reason: 'pile-up report completion effects');
      final waiting = rig.machine.currentState as WaitingHisExchange;
      expect(waiting.accentDir, 'UK');

      final nextRound = rig.nextState<WaitingCallCopy>(
        reason: 'working the switched caller to advance to the next round',
      );
      rig.input
        ..onCallEdit('2M0NZB')
        ..onExchangeEdit('519');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await nextRound;
      await rig.settle(reason: 'pile-up sign-off effects to finish');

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
      await rig.settle(reason: 'sign-off and prepared next round to finish');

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
      await rig.settle(
        reason: 'S&P sign-off effects to advance to the next CQ',
      );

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
      await _bounded(loader.started, 'S&P sign-off audio load to start');
      rig.input.clear();
      loader.release();
      await handling;
      await rig.settle(reason: 'S&P sign-off effects after the gated load');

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
      await rig.settle(reason: 'S&P sign-off effects with the locked accent');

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

      final nextDrawn = rig.waitForAnswerCalls(
        1,
        reason: 'the next question to be drawn before TU finishes',
      );
      await rig.submit('B100IARU', '59 001');
      await nextDrawn;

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
      final nextRound = rig.nextState<WaitingCallCopy>(
        reason: 'TU completion to replace the round',
      );
      engine.segments.single.finish();
      await nextRound;
      await rig.settle(reason: 'round replacement effects after TU finishes');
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

      final nextDrawn = rig.waitForAnswerCalls(
        1,
        reason: 'the next S&P question to be drawn before audio finishes',
      );
      rig.input
        ..onCallEdit('A1AAA')
        ..onExchangeEdit('007');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await nextDrawn;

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

      final nextRound = rig.nextState<SpListeningCq>(
        reason: 'his TU completion to replace the S&P round',
      );
      engine.segments[before + 1].finish();
      await nextRound;
      await rig.settle(reason: 'S&P round replacement effects to finish');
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

      final nextDrawn = rig.waitForAnswerCalls(
        1,
        reason: 'the next question to be drawn before Esc',
      );
      await rig.submit('B100IARU', '59 001');
      await nextDrawn;
      expect(rig.machine.currentState, isA<SigningOff>());

      final nextRound = rig.nextState<WaitingCallCopy>(
        reason: 'Esc during sign-off to replace the round',
      );
      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await nextRound;
      await rig.settle(reason: 'Esc sign-off round replacement effects');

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

      final nextDrawn = rig.waitForAnswerCalls(
        1,
        reason: 'the next question to be drawn before dispose',
      );
      await rig.submit('B100IARU', '59 001');
      await nextDrawn;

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
      await rig.settle(reason: 'failed prefetch sign-off effects to finish');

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
      final retryScheduler = _ManualTimerScheduler();
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        retryTimeout: const Duration(milliseconds: 20),
        retryTimerFactory: retryScheduler.create,
      );
      addTearDown(rig.dispose);

      await rig.handler.runEffects(initialEffectsFor(rig.machine.currentState));
      expect(retryScheduler.activeTimers, 1);
      final timedOut = rig.nextEvent<EvtIdleTimeout>(
        reason: 'the idle timeout transition',
      );
      retryScheduler.advance(const Duration(milliseconds: 19));
      await pumpEventQueue();
      expect(retryScheduler.activeTimers, 1);
      expect(rig.transitions.any((t) => t.event is EvtIdleTimeout), isFalse);
      retryScheduler.advance(const Duration(milliseconds: 1));
      await timedOut;
      await rig.settle(reason: 'idle timeout replay effects');

      expect(rig.transitions.any((t) => t.event is EvtIdleTimeout), isTrue);
    });

    test('NO COPY while he asks for my exchange requeues the caller', () async {
      final rig = await _rig(initialState: _askingMyExchange());
      addTearDown(rig.dispose);

      await rig.operationHandler.handleOperationEvent(OperationEvent.nil);
      await rig.settle(reason: 'NO COPY effects to replace the round');

      expect(rig.answers.lastRequeueCallsign, 'B100IARU');
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });

    test('NO COPY during my report requeues the caller', () async {
      final rig = await _rig(initialState: _waitingCallCopy());
      addTearDown(rig.dispose);

      rig.input.onCallEdit('ZB');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.waitForPostReportTimer();

      final replaced = rig.nextState<WaitingCallCopy>(
        reason: 'NO COPY to replace the reported round',
      );
      await rig.operationHandler.handleOperationEvent(OperationEvent.nil);
      await replaced;
      await rig.settle(reason: 'NO COPY effects to finish');

      expect(rig.answers.lastRequeueCallsign, '2M0NZB');

      // The abandoned report must not deliver its late completion.
      final transitionCount = rig.transitions.length;
      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await rig.advancePostReport(const Duration(milliseconds: 300));
      expect(rig.transitions.length, transitionCount);
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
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
        await rig.settle(reason: 'standalone abandon effects to finish');

        expect(rig.answers.calls, 1);
      },
    );
  });

  group('单字母选台端到端', () {
    test('working a non-primary caller from a single-letter copy records the '
        'target and consumes only that caller', () async {
      final rig = await _rig(initialState: _questionFive());
      addTearDown(rig.dispose);

      final waitingForExchange = rig.nextState<WaitingHisExchange>(
        reason: 'single-letter report completion to wait for his exchange',
      );
      rig.input.onCallEdit('N');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SendingMyReport>());
      expect((rig.machine.currentState as SendingMyReport).submitCall, 'N');

      await rig.waitForPostReportTimer();
      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await waitingForExchange;
      await rig.settle(reason: 'single-letter report completion effects');
      final waiting = rig.machine.currentState;
      expect(waiting, isA<WaitingHisExchange>());
      expect((waiting as WaitingHisExchange).currentCallAnswer, 'JA1DVN');
      expect(waiting.currentExchangeAnswer, '1350');

      final nextRound = rig.nextState<WaitingCallCopy>(
        reason: 'working the selected caller to advance to the next round',
      );
      rig.input.onExchangeEdit('1350');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await nextRound;
      await rig.settle(reason: 'single-letter sign-off effects to finish');

      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'N');
      expect(qsos.single.callsignCorrect, 'JA1DVN');
      expect(qsos.single.exchange, '1350');
      expect(qsos.single.exchangeCorrect, '1350');
      expect(rig.answers.lastWorkedCallsign, 'JA1DVN');
    });
  });

  group('未命中 Enter 行为矩阵', () {
    test(
      'B01 unmatched Enter reads the drawn call once and keeps the round',
      () async {
        final fixture = await _startUnmatched(stage: _UnmatchedStage.playing);
        final rig = fixture.rig;
        final loader = fixture.loader;

        expect(fixture.initialHandled, isTrue);
        final state = rig.machine.currentState;
        expect(state, isA<WaitingCallCopy>());
        final waiting = state as WaitingCallCopy;
        expect(waiting.currentCallAnswer, 'AB4LD');
        expect(waiting.currentExchangeAnswer, '208');
        expect(waiting.pileupCallsigns, const [
          'AB4LD',
          '2M0NZB',
          'K7ZZ',
          'WW7XX',
        ]);
        expect(waiting.narrowedCallsigns, isNull);
        expect(waiting.pileup.exchanges['2M0NZB'], '519');
        expect(waiting.pileupAccents['2M0NZB'], 'UK');
        expect(rig.input.hisCall, 'W9QQ');
        expect(rig.input.exchange, '');

        expect(loader.ownCalls, ['W9QQ']);
        expect(fixture.engine.segments, hasLength(1));
        expect(fixture.player.isPlaying(), isTrue);
        expect(loader.pieces, 0);
        expect(fixture.scheduler.activeTimers, 0);
        expect(await rig.database.select(rig.database.qsoTable).get(), isEmpty);
        expect(rig.answers.calls, 0);

        expect(rig.transitions.last.effects, hasLength(1));
        expect(
          rig.transitions.last.effects.single,
          isA<SendUnmatchedCallThenReplay>(),
        );
        expect(rig.transitions.last.effects.whereType<PlayMyAudio>(), isEmpty);
        expect(rig.transitions.last.effects.whereType<MoveFocus>(), isEmpty);
        expect(rig.transitions.last.effects.whereType<ClearInput>(), isEmpty);
        expect(
          rig.transitions.last.effects.whereType<NotifyIgnoredShortcut>(),
          isEmpty,
        );
      },
    );

    test(
      'B02 the 500 ms replay timer starts only when our readback finishes',
      () async {
        final fixture = await _startUnmatched(stage: _UnmatchedStage.playing);
        final loader = fixture.loader;
        final scheduler = fixture.scheduler;
        final engine = fixture.engine;

        scheduler.advance(const Duration(seconds: 2));
        await pumpEventQueue();
        expect(scheduler.activeTimers, 0);
        expect(loader.pieces, 0);
        expect(engine.segments, hasLength(1));
        expect(fixture.player.isPlaying(), isTrue);

        engine.segments.single.finish();
        await pumpEventQueue();
        expect(scheduler.activeTimers, 1);
        expect(loader.pieces, 0);
        expect(engine.segments, hasLength(1));

        scheduler.advance(const Duration(milliseconds: 499));
        await pumpEventQueue();
        expect(loader.pieces, 0);

        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(loader.pieces, 4);
        expect(loader.pieceCalls, const ['AB4LD', '2M0NZB', 'K7ZZ', 'WW7XX']);
        expect(loader.pieceAccents, const ['US', 'UK', 'US', 'US']);
        expect(engine.segments, hasLength(2));
        expect(fixture.player.isPlaying(), isTrue);
      },
    );

    test(
      'B03 another wrong call replaces the request and restarts its hold',
      () async {
        final fixture = await _startUnmatched(stage: _UnmatchedStage.hold);
        final rig = fixture.rig;
        final loader = fixture.loader;
        final scheduler = fixture.scheduler;
        expect(scheduler.activeTimers, 1);

        rig.input.onCallEdit('QQQQQQ');
        await pumpEventQueue();
        expect(scheduler.activeTimers, 0);

        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ', 'QQQQQQ']);
        expect(loader.pieces, 0);
        expect(fixture.engine.segments, hasLength(2));

        fixture.engine.segments.last.finish();
        await pumpEventQueue();
        expect(scheduler.activeTimers, 1);
        scheduler.advance(const Duration(milliseconds: 499));
        await pumpEventQueue();
        expect(loader.pieces, 0);
        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(loader.pieces, 4);
      },
    );

    test(
      'B03 editing away and back to the same call is still a new request',
      () async {
        final fixture = await _startUnmatched(stage: _UnmatchedStage.hold);
        final rig = fixture.rig;
        final loader = fixture.loader;
        final scheduler = fixture.scheduler;

        rig.input
          ..onCallEdit('QQQQQQ')
          ..onCallEdit('W9QQ');
        await pumpEventQueue();
        expect(scheduler.activeTimers, 0);

        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ', 'W9QQ']);
        expect(fixture.engine.segments, hasLength(2));

        fixture.engine.segments.last.finish();
        await pumpEventQueue();
        expect(scheduler.activeTimers, 1);
        scheduler.advance(const Duration(milliseconds: 499));
        await pumpEventQueue();
        expect(loader.pieces, 0);
        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(loader.pieces, 4);
      },
    );

    for (final stage in _UnmatchedStage.values) {
      group('B04 ${stage.name}', () {
        test(
          'editing only the exchange cancels without cutting our clip',
          () async {
            final fixture = await _startUnmatched(stage: stage);
            fixture.rig.input.onExchangeEdit('123');
            await pumpEventQueue();
            expect(fixture.scheduler.activeTimers, 0);
            expect(fixture.loader.pieces, 0);

            if (stage == _UnmatchedStage.composing) {
              fixture.loader.releaseOwnCall();
              await pumpEventQueue();
              expect(fixture.engine.segments, isEmpty);
            } else if (stage == _UnmatchedStage.playing) {
              expect(fixture.engine.segments, hasLength(1));
              expect(fixture.player.isPlaying(), isTrue);
              fixture.engine.segments.single.finish();
              await pumpEventQueue();
            }
            fixture.scheduler.advance(const Duration(seconds: 1));
            await pumpEventQueue();
            expect(fixture.loader.pieces, 0);
            expect(fixture.scheduler.activeTimers, 0);
            expect(fixture.rig.machine.currentState, isA<WaitingCallCopy>());
          },
        );

        test(
          'a matching ZB submission sends normally and drops the old replay',
          () async {
            final fixture = await _startUnmatched(stage: stage);
            final beforeSegments = fixture.engine.segments.length;
            final rig = fixture.rig;

            rig.input.onCallEdit('ZB');
            await pumpEventQueue();
            expect(fixture.scheduler.activeTimers, 0);
            final handled = await rig.operationHandler.handleOperationEvent(
              OperationEvent.submit,
            );
            await pumpEventQueue();
            expect(handled, isTrue);
            final state = rig.machine.currentState as SendingMyReport;
            expect(state.currentCallAnswer, '2M0NZB');
            expect(state.currentExchangeAnswer, '519');
            expect(state.submitCall, 'ZB');
            expect(fixture.loader.ownCalls, contains('ZB'));

            fixture.loader.releaseOwnCall();
            await pumpEventQueue();
            expect(fixture.engine.segments, hasLength(beforeSegments + 1));
            fixture.scheduler.advance(const Duration(seconds: 1));
            await pumpEventQueue();
            expect(fixture.loader.pieces, 0);
            expect(fixture.scheduler.activeTimers, 0);
          },
        );

        test('Esc cancels the request and stops our clip', () async {
          final fixture = await _startUnmatched(stage: stage);
          final rig = fixture.rig;
          await rig.operationHandler.handleOperationEvent(
            OperationEvent.cancel,
          );
          await pumpEventQueue();
          expect(fixture.scheduler.activeTimers, 0);
          if (stage == _UnmatchedStage.playing) {
            expect(fixture.player.isPlaying(), isFalse);
          }
          fixture.loader.releaseOwnCall();
          await pumpEventQueue();
          fixture.scheduler.advance(const Duration(seconds: 1));
          await pumpEventQueue();
          expect(fixture.loader.pieces, 0);
          expect(fixture.scheduler.activeTimers, 0);
          expect(fixture.player.isPlaying(), isFalse);
          expect(
            rig.transitions.last.effects
                .whereType<UpdateRetryTimer>()
                .single
                .policy,
            RetryTimerPolicy.arm,
          );
          expect(rig.machine.currentState, isA<WaitingCallCopy>());
        });

        test('AGN still replays the whole group on its own', () async {
          final fixture = await _startUnmatched(stage: stage);
          final rig = fixture.rig;
          final beforeSegments = fixture.engine.segments.length;

          await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
          await pumpEventQueue();
          fixture.loader.releaseOwnCall();
          await pumpEventQueue();
          expect(fixture.loader.pieces, 4);
          final expectedSegments = stage == _UnmatchedStage.composing
              ? 1
              : beforeSegments + 1;
          expect(fixture.engine.segments, hasLength(expectedSegments));

          fixture.scheduler.advance(const Duration(seconds: 1));
          await pumpEventQueue();
          expect(fixture.loader.pieces, 4);
          expect(fixture.scheduler.activeTimers, 0);
          fixture.engine.segments.last.finish();
          await pumpEventQueue();
          // AGN's queued group replay starts after AGN itself ends.
          expect(fixture.engine.segments, hasLength(expectedSegments + 1));
        });

        test('a replacement question cancels the old request', () async {
          final fixture = await _startUnmatched(stage: stage);
          final rig = fixture.rig;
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
          expect(fixture.scheduler.activeTimers, 0);
          final segmentsBeforeRelease = fixture.engine.segments.length;
          fixture.loader.releaseOwnCall();
          await pumpEventQueue();
          expect(fixture.engine.segments, hasLength(segmentsBeforeRelease));
          fixture.scheduler.advance(const Duration(seconds: 1));
          await pumpEventQueue();
          expect(fixture.loader.pieces, 0);
          expect(fixture.scheduler.activeTimers, 0);
          final state = rig.machine.currentState as WaitingCallCopy;
          expect(state.currentCallAnswer, 'C3CCC');
        });

        test('pause cancels and resume never replays the old group', () async {
          final fixture = await _startUnmatched(stage: stage);
          final rig = fixture.rig;
          rig.handler.pause();
          fixture.player.pause();
          await pumpEventQueue();
          expect(fixture.scheduler.activeTimers, 0);
          fixture.loader.releaseOwnCall();
          await pumpEventQueue();

          rig.handler.resume();
          fixture.player.resume();
          await pumpEventQueue();
          if (stage == _UnmatchedStage.playing) {
            fixture.engine.segments.single.finish();
            await pumpEventQueue();
          }
          fixture.scheduler.advance(const Duration(seconds: 1));
          await pumpEventQueue();
          expect(fixture.loader.pieces, 0);
          expect(fixture.scheduler.activeTimers, 0);
          expect(rig.machine.currentState, isA<WaitingCallCopy>());
        });

        test('disposing the handler cancels the request', () async {
          final fixture = await _startUnmatched(stage: stage);
          fixture.rig.handler.dispose();
          await pumpEventQueue();
          expect(fixture.scheduler.activeTimers, 0);
          fixture.loader.releaseOwnCall();
          await pumpEventQueue();
          if (fixture.engine.segments.isNotEmpty) {
            fixture.engine.segments.last.finish();
            await pumpEventQueue();
          }
          fixture.scheduler.advance(const Duration(seconds: 1));
          await pumpEventQueue();
          expect(fixture.loader.pieces, 0);
          expect(fixture.scheduler.activeTimers, 0);
        });
      });
    }

    test('B05 identical Enter during group load coalesces; submitting after '
        'the group is queued starts a new readback', () async {
      final fixture = await _startUnmatched(
        stage: _UnmatchedStage.hold,
        gateGroupLoad: true,
      );
      final rig = fixture.rig;
      final loader = fixture.loader;
      final scheduler = fixture.scheduler;
      final engine = fixture.engine;

      scheduler.advance(const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(loader.pieces, 4, reason: 'all four loads are in flight');
      expect(engine.segments, hasLength(1));

      final handled = await rig.operationHandler.handleOperationEvent(
        OperationEvent.submit,
      );
      await pumpEventQueue();
      expect(handled, isTrue);
      expect(loader.ownCalls, ['W9QQ']);
      expect(loader.pieces, 4, reason: 'no second group composition');
      expect(engine.segments, hasLength(1));
      expect(scheduler.activeTimers, 0);

      loader.releaseGroupLoad();
      await pumpEventQueue();
      await pumpEventQueue();
      expect(loader.pieces, 4);
      expect(
        engine.segments,
        hasLength(2),
        reason: 'group queued exactly once',
      );

      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(loader.ownCalls, ['W9QQ', 'W9QQ']);
      expect(engine.segments, hasLength(3));
      expect(loader.pieces, 4);
    });

    test('B06 editing to a new request during group load drops the stale PCM '
        'without touching the new request', () async {
      final fixture = await _startUnmatched(
        stage: _UnmatchedStage.hold,
        gateGroupLoad: true,
      );
      final rig = fixture.rig;
      final loader = fixture.loader;
      final scheduler = fixture.scheduler;
      final engine = fixture.engine;

      scheduler.advance(const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(loader.pieces, 4);
      expect(engine.segments, hasLength(1));

      rig.input.onCallEdit('QQQQQQ');
      await pumpEventQueue();
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(loader.ownCalls, ['W9QQ', 'QQQQQQ']);
      expect(engine.segments, hasLength(2));
      expect(scheduler.activeTimers, 0);

      loader.releaseGroupLoad();
      await pumpEventQueue();
      expect(engine.segments, hasLength(2), reason: 'stale group PCM dropped');
      expect(fixture.player.isPlaying(), isTrue);
      expect(scheduler.activeTimers, 0, reason: 'stale load starts no timer');

      engine.segments.last.finish();
      await pumpEventQueue();
      expect(
        scheduler.activeTimers,
        1,
        reason: 'new request still owns the 500 ms hold',
      );
      scheduler.advance(const Duration(milliseconds: 499));
      await pumpEventQueue();
      expect(loader.pieces, 4);
      scheduler.advance(const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(loader.pieces, 8, reason: 'only the new request loads the group');
      expect(engine.segments, hasLength(3));
    });

    test(
      'B06 replacing the question during group load drops the stale PCM',
      () async {
        final fixture = await _startUnmatched(
          stage: _UnmatchedStage.hold,
          gateGroupLoad: true,
        );
        final rig = fixture.rig;
        final loader = fixture.loader;
        final scheduler = fixture.scheduler;
        final engine = fixture.engine;

        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(loader.pieces, 4);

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
        final segmentsBeforeRelease = engine.segments.length;
        expect(segmentsBeforeRelease, 2);
        loader.releaseGroupLoad();
        await pumpEventQueue();
        expect(engine.segments, hasLength(segmentsBeforeRelease));
        expect(fixture.player.isPlaying(), isTrue);
        expect(scheduler.activeTimers, 0);
        scheduler.advance(const Duration(seconds: 1));
        await pumpEventQueue();
        expect(loader.pieces, 4);
        expect(
          (rig.machine.currentState as WaitingCallCopy).currentCallAnswer,
          'C3CCC',
        );
      },
    );

    test(
      'B07 semicolon keeps its immediate delayed replay without readback',
      () async {
        final engine = _ControllableAudioEngine();
        final player = AudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader();
        final scheduler = _ManualTimerScheduler();
        final rig = await _rig(
          initialState: _waitingCallCopy(),
          audioLoader: loader,
          audioPlayer: player,
          delayedReplayTimerFactory: scheduler.create,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });
        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(
          OperationEvent.hisCallAndMyExchange,
        );
        await pumpEventQueue();
        expect(loader.ownCalls, isEmpty);
        expect(scheduler.activeTimers, 1);
        expect(loader.pieces, 0);
        scheduler.advance(const Duration(milliseconds: 500));
        await pumpEventQueue();
        expect(loader.pieces, 4);
        expect(
          (rig.machine.currentState as WaitingCallCopy).narrowedCallsigns,
          isNull,
        );
      },
    );

    test(
      'B07 F2 miss in the repeat phase keeps the old full-group replay',
      () async {
        final engine = _ControllableAudioEngine();
        final player = AudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader();
        final scheduler = _ManualTimerScheduler();
        final rig = await _rig(
          initialState: _heRepeating(),
          audioLoader: loader,
          audioPlayer: player,
          delayedReplayTimerFactory: scheduler.create,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });
        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(OperationEvent.exch);
        await pumpEventQueue();
        expect(loader.ownCalls, isEmpty);
        expect(scheduler.activeTimers, 1);
        scheduler.advance(const Duration(milliseconds: 500));
        await pumpEventQueue();
        expect(loader.pieces, 4);
        expect(rig.machine.currentState, isA<WaitingCallCopy>());
      },
    );

    test(
      'B07 F5 reads once and decides only after the transmission finishes',
      () async {
        final engine = _ControllableAudioEngine();
        final player = AudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader();
        final scheduler = _ManualTimerScheduler();
        final rig = await _rig(
          initialState: _waitingCallCopy(),
          audioLoader: loader,
          audioPlayer: player,
          delayedReplayTimerFactory: scheduler.create,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });
        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ']);
        expect(loader.pieces, 0);
        expect(scheduler.activeTimers, 0);
        expect(rig.machine.currentState, isA<WaitingCallCopy>());

        engine.segments.single.finish();
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ']);
        expect(scheduler.activeTimers, 1);
        expect(loader.pieces, 0);
        scheduler.advance(const Duration(milliseconds: 500));
        await pumpEventQueue();
        expect(loader.pieces, 4);
      },
    );

    test('B07 ambiguous Enter still replays only the subset', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader();
      final scheduler = _ManualTimerScheduler();
      final rig = await _rig(
        initialState: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: ['AB4LD', '2M0NZB', 'K7ZZ', 'W7ZZ'],
            exchanges: {
              'AB4LD': '208',
              '2M0NZB': '519',
              'K7ZZ': '104',
              'W7ZZ': '305',
            },
            accents: {
              'AB4LD': 'US',
              '2M0NZB': 'UK',
              'K7ZZ': 'US',
              'W7ZZ': 'US',
            },
          ),
        ),
        audioLoader: loader,
        audioPlayer: player,
        delayedReplayTimerFactory: scheduler.create,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });
      rig.input.onCallEdit('ZZ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(loader.ownCalls, isEmpty);
      expect(loader.pieceCalls, const ['K7ZZ', 'W7ZZ']);
      expect(loader.pieces, 2);
      expect(scheduler.activeTimers, 0);
      final state = rig.machine.currentState as WaitingCallCopy;
      expect(state.narrowedCallsigns, const ['K7ZZ', 'W7ZZ']);
    });

    test(
      'B07 empty Enter replays the full group without reading our call',
      () async {
        final engine = _ControllableAudioEngine();
        final player = AudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader();
        final scheduler = _ManualTimerScheduler();
        final rig = await _rig(
          initialState: _waitingCallCopy().withNarrowedCallsigns(const [
            'K7ZZ',
          ]),
          audioLoader: loader,
          audioPlayer: player,
          delayedReplayTimerFactory: scheduler.create,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, isEmpty);
        expect(loader.pieces, 4);
        expect(scheduler.activeTimers, 0);
        expect(
          rig.transitions.last.effects.whereType<SendUnmatchedCallThenReplay>(),
          isEmpty,
        );
        expect(
          (rig.machine.currentState as WaitingCallCopy).narrowedCallsigns,
          isNull,
        );
      },
    );

    test('B08 E2 reads KK3K once then works K8LS and logs one QSO', () async {
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader();
      final scheduler = _ManualTimerScheduler();
      final rig = await _rig(
        initialState: _e2Waiting(),
        audioLoader: loader,
        audioPlayer: player,
        delayedReplayTimerFactory: scheduler.create,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('KK3K');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      expect(loader.ownCalls.where((call) => call == 'KK3K'), hasLength(1));
      expect(engine.segments, hasLength(1));
      engine.segments.single.finish();
      await pumpEventQueue();
      expect(scheduler.activeTimers, 1);

      rig.input.onCallEdit('S');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
      await pumpEventQueue();
      expect(scheduler.activeTimers, 0);
      engine.segments.last.finish();
      await pumpEventQueue();
      final repeat = rig.machine.currentState as HeRepeatingCall;
      expect(repeat.currentCallAnswer, 'K8LS');
      expect(repeat.currentExchangeAnswer, '1782');
      expect(repeat.accentDir, 'DE');

      final waitingForExchange = rig.nextState<WaitingHisExchange>(
        reason: 'B08 report completion to wait for his exchange',
      );
      rig.input.onCallEdit('K8LS');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await pumpEventQueue();
      final reporting = rig.machine.currentState as SendingMyReport;
      expect(reporting.currentCallAnswer, 'K8LS');
      expect(reporting.currentExchangeAnswer, '1782');
      expect(reporting.focusOnComplete, QsoFocusTarget.exchange);
      expect(rig.transitions.last.effects.whereType<MoveFocus>(), isEmpty);

      engine.segments.last.finish();
      await rig.waitForPostReportTimer();
      await rig.advancePostReport(const Duration(milliseconds: 499));
      expect(rig.machine.currentState, isA<SendingMyReport>());
      await rig.advancePostReport(const Duration(milliseconds: 1));
      await waitingForExchange;
      await rig.settle(reason: 'B08 report completion effects');
      expect(rig.machine.currentState, isA<WaitingHisExchange>());
      expect(
        rig.transitions.last.effects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );

      final nextDrawn = rig.waitForAnswerCalls(
        1,
        reason: 'the next question to be drawn before signing off',
      );
      rig.input.onExchangeEdit('1782');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await nextDrawn;
      await pumpEventQueue();
      expect(rig.machine.currentState, isA<SigningOff>());
      final qsos = await rig.database.select(rig.database.qsoTable).get();
      expect(qsos, hasLength(1));
      expect(qsos.single.callsign, 'K8LS');
      expect(qsos.single.callsignCorrect, 'K8LS');
      expect(qsos.single.exchange, '1782');
      expect(qsos.single.exchangeCorrect, '1782');
      expect(loader.ownCalls.where((call) => call == 'KK3K'), hasLength(1));
      expect(loader.pieces, 0);
    });

    test(
      'B08 a single-caller Run keeps the original correction path',
      () async {
        final engine = _ControllableAudioEngine();
        final player = AudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader();
        final scheduler = _ManualTimerScheduler();
        final rig = await _rig(
          initialState: _waitingCallCopySingle(),
          audioLoader: loader,
          audioPlayer: player,
          delayedReplayTimerFactory: scheduler.create,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });
        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        final report = rig.machine.currentState as SendingMyReport;
        expect(report.currentCallAnswer, 'YH7BAR');
        expect(
          rig.transitions.last.effects.whereType<SendUnmatchedCallThenReplay>(),
          isEmpty,
        );
        expect(
          rig.transitions.last.effects.whereType<PlayMyAudio>(),
          hasLength(1),
        );
        expect(scheduler.activeTimers, 0);
        expect(loader.pieces, 0);
      },
    );

    test(
      'B09 identical text notifications keep the hold; a real edit cancels',
      () async {
        final fixture = await _startUnmatched(stage: _UnmatchedStage.hold);
        final rig = fixture.rig;
        final loader = fixture.loader;
        final scheduler = fixture.scheduler;

        rig.input
          ..onCallEdit('W9QQ')
          ..onExchangeEdit('');
        await pumpEventQueue();
        expect(scheduler.activeTimers, 1);
        expect(loader.ownCalls, ['W9QQ']);

        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(loader.pieces, 4);

        final second = await _startUnmatched(stage: _UnmatchedStage.hold);
        second.rig.input.onExchangeEdit('123');
        await pumpEventQueue();
        expect(second.scheduler.activeTimers, 0);
        second.scheduler.advance(const Duration(seconds: 1));
        await pumpEventQueue();
        expect(second.loader.pieces, 0);
      },
    );

    test('B10 repeated Enter while reading back reads once and never resets '
        'the replay deadline', () async {
      final fixture = await _startUnmatched(
        stage: _UnmatchedStage.playing,
        initial: _e1Waiting(),
        call: 'DK2KK',
      );
      final rig = fixture.rig;
      final loader = fixture.loader;
      final scheduler = fixture.scheduler;
      final engine = fixture.engine;

      // Five rapid presses while our clip is still playing.
      var elapsed = 0;
      for (final at in const [0, 363, 558, 768, 931]) {
        scheduler.advance(Duration(milliseconds: at - elapsed));
        elapsed = at;
        await pumpEventQueue();
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
      }
      expect(loader.ownCalls, ['DK2KK']);
      expect(engine.segments, hasLength(1));
      expect(loader.pieces, 0);
      expect(scheduler.activeTimers, 0);

      engine.segments.single.finish();
      await pumpEventQueue();
      expect(scheduler.activeTimers, 1);
      expect(loader.pieces, 0);

      // Presses at 150, 300 and 499 ms after our clip ended must neither read
      // again nor restart the 500 ms timer.
      for (final delta in const [150, 150, 199]) {
        scheduler.advance(Duration(milliseconds: delta));
        await pumpEventQueue();
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, ['DK2KK']);
        expect(loader.pieces, 0);
        expect(scheduler.activeTimers, 1);
      }
      scheduler.advance(const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(loader.pieces, 4);
      expect(loader.ownCalls, ['DK2KK']);
      expect(engine.segments, hasLength(2));
      expect(scheduler.activeTimers, 0);
    });

    test(
      'B11 failed composition releases the request and lets Enter retry',
      () async {
        final setup = await _rigWithLoader(
          _PileupPieceLoader()..failOwnCall = true,
        );
        final rig = setup.rig;
        final loader = setup.loader;
        final scheduler = setup.scheduler;

        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ']);
        expect(setup.engine.segments, isEmpty);
        expect(loader.pieces, 0);
        expect(scheduler.activeTimers, 0);
        expect(
          rig.transitions.last.effects.whereType<NotifyIgnoredShortcut>(),
          isEmpty,
        );

        loader.failOwnCall = false;
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ', 'W9QQ']);
        expect(setup.engine.segments, hasLength(1));
      },
    );

    test('B11 empty PCM releases the request and lets Enter retry', () async {
      final setup = await _rigWithLoader(_PileupPieceLoader());
      addTearDown(setup.rig.dispose);
      setup.loader.emptyOwnCall = true;
      setup.rig.input.onCallEdit('W9QQ');
      await setup.rig.operationHandler.handleOperationEvent(
        OperationEvent.submit,
      );
      await pumpEventQueue();
      expect(setup.loader.ownCalls, ['W9QQ']);
      expect(setup.engine.segments, isEmpty);
      expect(setup.scheduler.activeTimers, 0);

      setup.loader.emptyOwnCall = false;
      await setup.rig.operationHandler.handleOperationEvent(
        OperationEvent.submit,
      );
      await pumpEventQueue();
      expect(setup.loader.ownCalls, ['W9QQ', 'W9QQ']);
      expect(setup.engine.segments, hasLength(1));
    });

    test(
      'B11 a failing group load releases the request and lets Enter retry',
      () async {
        final fixture = await _startUnmatched(stage: _UnmatchedStage.hold);
        final rig = fixture.rig;
        final loader = fixture.loader;
        final scheduler = fixture.scheduler;
        final engine = fixture.engine;

        loader.failGroupPieces = true;
        scheduler.advance(const Duration(milliseconds: 1));
        await pumpEventQueue();
        await pumpEventQueue();
        expect(loader.pieces, 4);
        expect(engine.segments, hasLength(1), reason: 'no group audio queued');
        expect(scheduler.activeTimers, 0);
        expect(
          rig.transitions.last.effects.whereType<NotifyIgnoredShortcut>(),
          isEmpty,
        );

        loader.failGroupPieces = false;
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await pumpEventQueue();
        expect(loader.ownCalls, ['W9QQ', 'W9QQ']);
        expect(engine.segments, hasLength(2));
        engine.segments.last.finish();
        await pumpEventQueue();
        expect(scheduler.activeTimers, 1);
        scheduler.advance(const Duration(milliseconds: 500));
        await pumpEventQueue();
        expect(loader.pieces, 8);
        expect(engine.segments, hasLength(3));
      },
    );

    test(
      'a late unmatched batch on a paused or disposed handler is ignored',
      () async {
        final setup = await _rigWithLoader(_PileupPieceLoader());
        final rig = setup.rig;
        rig.input.onCallEdit('W9QQ');
        final effect = SendUnmatchedCallThenReplay(
          input: InputSnapshot(
            call: 'W9QQ',
            exchange: '',
            editRevision: rig.input.editRevision,
          ),
          replay: DelayedRemoteAudio(
            delay: const Duration(milliseconds: 500),
            playType: PlayCall(callToPlay: 'W9QQ'),
            voice: const RemoteVoice(targetCall: 'W9QQ'),
          ),
        );

        rig.handler.pause();
        await rig.handler.runEffects([effect]);
        await pumpEventQueue();
        rig.handler.resume();
        rig.handler.dispose();
        await rig.handler.runEffects([effect]);
        await pumpEventQueue();

        expect(setup.loader.ownCalls, isEmpty);
        expect(setup.engine.segments, isEmpty);
        expect(setup.scheduler.activeTimers, 0);
      },
    );

    test('a stale snapshot is ignored before any readback', () async {
      final setup = await _rigWithLoader(_PileupPieceLoader());
      final rig = setup.rig;
      rig.input.onCallEdit('W9QQ');

      await rig.handler.runEffects([
        SendUnmatchedCallThenReplay(
          // The default revision 0 predates the edit above.
          input: const InputSnapshot(call: 'W9QQ', exchange: ''),
          replay: DelayedRemoteAudio(
            delay: const Duration(milliseconds: 500),
            playType: PlayCall(callToPlay: 'W9QQ'),
            voice: const RemoteVoice(targetCall: 'W9QQ'),
          ),
        ),
      ]);
      await pumpEventQueue();

      expect(setup.loader.ownCalls, isEmpty);
      expect(setup.engine.segments, isEmpty);
      expect(setup.scheduler.activeTimers, 0);
    });

    test(
      'a replacement batch restores the suspended listening timer',
      () async {
        final setup = await _rigWithLoader(
          _PileupPieceLoader(),
          retryTimeout: const Duration(milliseconds: 100),
        );
        final rig = setup.rig;
        await rig.handler.runEffects([UpdateRetryTimer(RetryTimerPolicy.arm)]);
        expect(setup.retryScheduler.activeTimers, 1);
        rig.input.onCallEdit('W9QQ');
        await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
        await _waitForCondition(
          () => setup.retryScheduler.activeTimers == 0,
          reason: 'the unmatched submit to suspend the listening timer',
        );
        expect(setup.scheduler.activeTimers, 0);

        await rig.handler.runEffects([MoveFocus(QsoFocusTarget.callSign)]);
        expect(
          setup.retryScheduler.activeTimers,
          1,
          reason: 'the replacement batch restores the listening timer',
        );
        final timedOut = rig.nextEvent<EvtIdleTimeout>(
          reason: 'the restored listening timer to expire',
        );
        setup.retryScheduler.advance(const Duration(milliseconds: 99));
        await pumpEventQueue();
        expect(setup.retryScheduler.activeTimers, 1);
        expect(
          rig.transitions.any(
            (transition) => transition.event is EvtIdleTimeout,
          ),
          isFalse,
        );
        setup.retryScheduler.advance(const Duration(milliseconds: 1));
        await timedOut;
        await rig.settle(reason: 'restored idle timeout replay effects');

        expect(
          rig.transitions.any(
            (transition) => transition.event is EvtIdleTimeout,
          ),
          isTrue,
        );
      },
    );

    test('a delayed replay effect restores the listening timer after an '
        'unmatched request', () async {
      final setup = await _rigWithLoader(
        _PileupPieceLoader(),
        retryTimeout: const Duration(milliseconds: 100),
      );
      final rig = setup.rig;
      await rig.handler.runEffects([UpdateRetryTimer(RetryTimerPolicy.arm)]);
      expect(setup.retryScheduler.activeTimers, 1);
      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _waitForCondition(
        () => setup.retryScheduler.activeTimers == 0,
        reason: 'the unmatched submit to suspend the listening timer',
      );

      await rig.handler.runEffects([
        DelayedRemoteAudio(
          delay: const Duration(milliseconds: 500),
          playType: PlayCall(callToPlay: 'W9QQ'),
          voice: const RemoteVoice(targetCall: 'W9QQ'),
        ),
      ]);
      await pumpEventQueue();
      expect(setup.scheduler.activeTimers, 1);
      expect(
        setup.retryScheduler.activeTimers,
        1,
        reason: 'the delayed replay effect restores the listening timer',
      );
      final timedOut = rig.nextEvent<EvtIdleTimeout>(
        reason: 'the restored listening timer to expire',
      );
      setup.retryScheduler.advance(const Duration(milliseconds: 99));
      await pumpEventQueue();
      expect(setup.retryScheduler.activeTimers, 1);
      expect(
        rig.transitions.any((transition) => transition.event is EvtIdleTimeout),
        isFalse,
      );
      setup.retryScheduler.advance(const Duration(milliseconds: 1));
      await timedOut;
      await rig.settle(reason: 'restored idle timeout replay effects');

      expect(
        rig.transitions.any((transition) => transition.event is EvtIdleTimeout),
        isTrue,
      );
    });

    test('B11 failure restores the 10 s idle timer', () async {
      final loader = _PileupPieceLoader()..failOwnCall = true;
      final retryScheduler = _ManualTimerScheduler();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        retryTimeout: const Duration(milliseconds: 40),
        retryTimerFactory: retryScheduler.create,
      );
      addTearDown(rig.dispose);
      await rig.handler.runEffects([UpdateRetryTimer(RetryTimerPolicy.arm)]);
      expect(retryScheduler.activeTimers, 1);
      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _waitForCondition(
        () =>
            retryScheduler.createdCount >= 2 &&
            retryScheduler.activeTimers == 1,
        reason: 'the failed readback to restore the listening timer',
      );
      final timedOut = rig.nextEvent<EvtIdleTimeout>(
        reason: 'the restored listening timer to expire',
      );
      retryScheduler.advance(const Duration(milliseconds: 39));
      await pumpEventQueue();
      expect(retryScheduler.activeTimers, 1);
      expect(
        rig.transitions.any((transition) => transition.event is EvtIdleTimeout),
        isFalse,
      );
      retryScheduler.advance(const Duration(milliseconds: 1));
      await timedOut;
      await rig.settle(reason: 'idle timeout replay effects');

      expect(
        rig.transitions.any((transition) => transition.event is EvtIdleTimeout),
        isTrue,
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
      await rig.settle(reason: 'S&P prefetch and round replacement to finish');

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
      await rig.settle(
        reason: 'pile-up prefetch and round replacement to finish',
      );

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
      await rig.settle(
        reason: 'prepared single caller round replacement to finish',
      );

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
      await rig.settle(reason: 'S&P NO COPY to requeue the caller');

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
      await rig.settle(reason: 'S&P NO COPY to requeue the caller');

      expect(rig.machine.currentState, isA<SpListeningCq>());
      expect(rig.transitions.any((t) => t.event is EvtRoundReplaced), isTrue);
    });

    test('a delayed replay that cannot load keeps the round listening', () async {
      final scheduler = _ManualTimerScheduler();
      final retryScheduler = _ManualTimerScheduler();
      final loader = _ToggleFailingAudioLoader();
      final engine = _ControllableAudioEngine();
      final player = AudioPlayer(engine: engine);
      await player.startPlay();
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        audioPlayer: player,
        delayedReplayTimerFactory: scheduler.create,
        retryTimeout: const Duration(milliseconds: 20),
        retryTimerFactory: retryScheduler.create,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.handler.runEffects([UpdateRetryTimer(RetryTimerPolicy.arm)]);
      expect(retryScheduler.activeTimers, 1);
      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _waitForCondition(
        () => retryScheduler.activeTimers == 0,
        reason: 'the unmatched submit to suspend the listening timer',
      );
      expect(engine.segments, hasLength(1));
      engine.segments.single.finish();
      await pumpEventQueue();
      expect(scheduler.activeTimers, 1);

      // The replay loads the same clip again: the backend is offline by then.
      loader.failNow = true;
      scheduler.advance(const Duration(milliseconds: 500));
      await pumpEventQueue();

      // A failed replay is swallowed: the phase is unchanged and the listening
      // timeout is re-armed, so the group still repeats.
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
      await _waitForCondition(
        () =>
            retryScheduler.createdCount >= 2 &&
            retryScheduler.activeTimers == 1,
        reason: 'the failed replay to restore the listening timer',
      );
      final timedOut = rig.nextEvent<EvtIdleTimeout>(
        reason: 'the restored listening timer to expire',
      );
      retryScheduler.advance(const Duration(milliseconds: 19));
      await pumpEventQueue();
      expect(retryScheduler.activeTimers, 1);
      expect(
        rig.transitions.any((transition) => transition.event is EvtIdleTimeout),
        isFalse,
      );
      retryScheduler.advance(const Duration(milliseconds: 1));
      await timedOut;
      await rig.settle(reason: 'failed replay timeout replay effects');
      expect(rig.transitions.any((t) => t.event is EvtIdleTimeout), isTrue);
    });
  });

  group('Pile-up 随机起播时序（播放链）', () {
    test('调度确实进入混音：预期偏移前静音，淡入后有能量，末台尾部完整', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _abcWaiting(),
        audioLoader: loader,
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.handler.runEffects(initialEffectsFor(rig.machine.currentState));
      await _waitForCondition(
        () => _pileupAdded(player).isNotEmpty,
        reason: 'initial pile-up mix',
      );

      final pcm = _pileupAdded(player).single.pcm;
      _expectPileupStarts(pcm, const [0, 9253, 20892]);
      _expectPileupTail(pcm, 20892);
      expect(_pileupAdded(player).single.isLevelNormalized, isTrue);
      expect(_pileupAdded(player).single.isQsbApplied, isTrue);
    });

    for (final later in [false, true]) {
      test('预合成${later ? '晚于' : '早于'}签字完成时只消费一次准备槽', () async {
        final tone = _testTone();
        final engine = _ControllableAudioEngine();
        final player = _RecordingAudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader(
          gateGroupLoad: later ? Completer<void>() : null,
          piecesForCallsign: (_) => [Uint8List.fromList(tone)],
        );
        final rig = await _rig(
          initialState: _waitingHisExchange(),
          audioLoader: loader,
          audioPlayer: player,
          answerSource: _StaticAnswerSource(_abcAnswer()),
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });

        await rig.submit('B100IARU', '59 001');
        await _waitForCondition(
          () => loader.pieces == 3,
          reason: 'prefetch group load started',
        );

        if (later) {
          expect(_pileupPrepared(player), isEmpty);
          engine.segments.single.finish();
          await _waitForCondition(
            () => rig.machine.currentState is WaitingCallCopy,
            reason: 'round replaced while prefetch is still loading',
          );
          expect(_pileupPrepared(player), isEmpty);
          expect(player.preparedHits, 0);
          loader.releaseGroupLoad();
        } else {
          await _waitForCondition(
            () => _pileupPrepared(player).isNotEmpty,
            reason: 'prefetch completed before sign-off',
          );
          engine.segments.single.finish();
        }

        await _waitForCondition(
          () =>
              player.preparedHits == 1 &&
              rig.machine.currentState is WaitingCallCopy,
          reason: 'prepared audio consumed once',
        );
        expect(_pileupPrepared(player), hasLength(1));
        expect(_pileupPrepared(player).single.isLevelNormalized, isTrue);
        expect(_pileupPrepared(player).single.isQsbApplied, isTrue);
        expect(_pileupAdded(player), isEmpty);
        expect(player.preparedHits, 1);
        expect(loader.pieces, 3);
      });
    }

    test('预合成失败回退后的混音字节与两个标志完全一致', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine)..failPrepare = true;
      await player.startPlay();
      final loader = _PileupPieceLoader(
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: loader,
        audioPlayer: player,
        answerSource: _StaticAnswerSource(_abcAnswer()),
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _waitForCondition(
        () => loader.pieces == 3 && _pileupPrepared(player).isNotEmpty,
        reason: 'failed prefetch recorded',
      );
      final prepared = _pileupPrepared(player).single;
      expect(prepared.isLevelNormalized, isTrue);
      expect(prepared.isQsbApplied, isTrue);

      engine.segments.single.finish();
      await _waitForCondition(
        () =>
            rig.machine.currentState is WaitingCallCopy &&
            _pileupAdded(player).isNotEmpty,
        reason: 'live fallback queued',
      );

      final added = _pileupAdded(player).single;
      expect(added.isLevelNormalized, isTrue);
      expect(added.isQsbApplied, isTrue);
      expect(added.pcm, orderedEquals(prepared.pcm));
      expect(player.preparedHits, 0);
      expect(loader.pieces, 6);
    });

    test('整组、歧义子集、AGN 恢复、空闲重试和未命中重播复用正确的时间表', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final scheduler = _ManualTimerScheduler();
      final rig = await _rig(
        initialState: _zzWaiting(),
        audioLoader: loader,
        audioPlayer: player,
        delayedReplayTimerFactory: scheduler.create,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.handler.runEffects(initialEffectsFor(rig.machine.currentState));
      await _waitForCondition(
        () => _pileupAdded(player).length == 1,
        reason: 'initial full-group playback',
      );
      final full = _pileupAdded(player).single.pcm;

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await _waitForCondition(
        () => _pileupAdded(player).length == 2,
        reason: 'AGN replay',
      );
      expect(_pileupAdded(player).last.pcm, orderedEquals(full));

      rig.input.onCallEdit('ZZ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _waitForCondition(
        () => _pileupAdded(player).length == 3,
        reason: 'ambiguous subset replay',
      );
      final subset = _pileupAdded(player).last.pcm;
      expect(subset, isNot(orderedEquals(full)));
      final subsetGaps = SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 0,
          callsigns: ['K7ZZ', 'W7ZZ'],
        ),
        gapRangeMs: const (min: 350, max: 600),
      );
      expect(subsetGaps, hasLength(1));
      final subsetOffset = (subsetGaps.single * 24 * 1.08).round();
      _expectPileupStarts(subset, [0, subsetOffset]);
      expect(
        (rig.machine.currentState as WaitingCallCopy).narrowedCallsigns,
        const ['K7ZZ', 'W7ZZ'],
      );

      await rig.operationHandler.handleOperationEvent(OperationEvent.agn);
      await _waitForCondition(
        () => _pileupAdded(player).length == 4,
        reason: 'AGN restores the full group',
      );
      expect(_pileupAdded(player).last.pcm, orderedEquals(full));
      expect(
        (rig.machine.currentState as WaitingCallCopy).narrowedCallsigns,
        isNull,
      );

      await rig.operationHandler.dispatch(EvtIdleTimeout());
      await _waitForCondition(
        () => _pileupAdded(player).length == 5,
        reason: 'idle retry replay',
      );
      expect(_pileupAdded(player).last.pcm, orderedEquals(full));

      final segmentsBeforeUnmatched = engine.segments.length;
      rig.input.onCallEdit('W9QQ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _waitForCondition(
        () =>
            loader.ownCalls.contains('W9QQ') &&
            engine.segments.length > segmentsBeforeUnmatched,
        reason: 'unmatched readback queued',
      );
      engine.segments.last.finish();
      await pumpEventQueue();
      await _waitForCondition(
        () => scheduler.activeTimers == 1,
        reason: 'unmatched replay hold armed',
      );
      scheduler.advance(const Duration(milliseconds: 500));
      await pumpEventQueue();
      await _waitForCondition(
        () => _pileupAdded(player).length == 6,
        reason: 'unmatched full-group replay',
      );
      expect(_pileupAdded(player).last.pcm, orderedEquals(full));

      rig.input.onCallEdit('ZZ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.submit);
      await _waitForCondition(
        () => _pileupAdded(player).length == 7,
        reason: 'repeated subset replay',
      );
      expect(_pileupAdded(player).last.pcm, orderedEquals(subset));
    });

    test('只剩一台或精确匹配后的单台响应沿用直接播放，不加前置等待', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        loadedAudio: tone,
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _waitingCallCopySingle(),
        audioLoader: loader,
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.handler.runEffects(initialEffectsFor(rig.machine.currentState));
      await _waitForCondition(
        () => player.addedCalls.any(
          (entry) =>
              !entry.isMyAudio &&
              !entry.isLevelNormalized &&
              !entry.isQsbApplied,
        ),
        reason: 'single caller playback',
      );
      final single = player.addedCalls.lastWhere(
        (entry) =>
            !entry.isMyAudio && !entry.isLevelNormalized && !entry.isQsbApplied,
      );
      expect(single.pcm, orderedEquals(tone));
      expect(loader.pieces, 0);
      expect(engine.segments, hasLength(1));
    });

    test('精确匹配后进入单台询问时同样不经过多台延迟', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        loadedAudio: tone,
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _waitingCallCopy(),
        audioLoader: loader,
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      rig.input.onCallEdit('K7ZZ');
      await rig.operationHandler.handleOperationEvent(OperationEvent.hisCall);
      await _waitForCondition(
        () => engine.segments.isNotEmpty,
        reason: 'readback queued',
      );
      engine.segments.last.finish();
      await _waitForCondition(
        () => rig.machine.currentState is HeAskingMyExchange,
        reason: 'exact match answered as a single caller',
      );
      await _waitForCondition(
        () => player.addedCalls.any(
          (entry) =>
              !entry.isMyAudio &&
              !entry.isLevelNormalized &&
              !entry.isQsbApplied,
        ),
        reason: 'single caller response queued',
      );
      final response = player.addedCalls.lastWhere(
        (entry) =>
            !entry.isMyAudio && !entry.isLevelNormalized && !entry.isQsbApplied,
      );
      expect(response.pcm, orderedEquals(tone));
      expect(loader.pieces, 0);
    });

    test('通联后补台的新题使用新轮次和实际出题顺序', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final callsignLoader = CallsignLoader()
        ..callSigns.addAll(const ['K1ABC', 'JA1XYZ', 'DL2DEF', 'G3ABC']);
      final generator = ContestAnswerGenerator(
        callsignLoader: callsignLoader,
        contestType: _FixedContestType(),
        profile: AnswerProfile(
          mode: TrainingMode.pileup,
          difficulty: TrainingDifficulty.standard.resolve(TrainingMode.pileup),
        ),
        random: SessionRandom(42),
      );
      final first = generator.generateAnswer();
      final rig = await _rig(
        initialState: _waitingHisExchange(
          call: first.callSign,
          exchange: first.exchange,
        ),
        audioLoader: loader,
        audioPlayer: player,
        answerSource: generator,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit(first.callSign, first.exchange);
      await _waitForCondition(
        () => _pileupPrepared(player).isNotEmpty,
        reason: 'refilled next question prefetched',
      );
      engine.segments.single.finish();
      await _waitForCondition(
        () =>
            rig.machine.currentState is WaitingCallCopy &&
            player.preparedHits == 1,
        reason: 'refilled question consumed its prepared mix',
      );

      final next = rig.machine.currentState as WaitingCallCopy;
      expect(next.pileupCallsigns, hasLength(3));
      expect(next.pileupCallsigns, isNot(orderedEquals(first.pileupCallsigns)));
      final gaps = SessionRandom.pileupGapsMs(
        PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 1,
          callsigns: next.pileupCallsigns,
        ),
        gapRangeMs: const (min: 350, max: 600),
      );
      final starts = _startsFromGaps(gaps);
      final offsets = _offsetsFromStarts(starts, 1.08);
      _expectPileupStarts(_pileupPrepared(player).single.pcm, offsets);
    });

    for (final event in [OperationEvent.cq, OperationEvent.nil]) {
      test('${event.name} 换题后按新轮次重新派生间隔', () async {
        final tone = _testTone();
        final engine = _ControllableAudioEngine();
        final player = _RecordingAudioPlayer(engine: engine);
        await player.startPlay();
        final loader = _PileupPieceLoader(
          piecesForCallsign: (_) => [Uint8List.fromList(tone)],
        );
        final source = _StaticAnswerSource(_abcAnswer());
        final rig = await _rig(
          initialState: _abcWaiting(),
          audioLoader: loader,
          audioPlayer: player,
          answerSource: source,
        );
        addTearDown(() async {
          player.stopPlay();
          await rig.dispose();
        });

        await rig.handler.runEffects(
          initialEffectsFor(rig.machine.currentState),
        );
        await _waitForCondition(
          () => _pileupAdded(player).length == 1,
          reason: 'initial round playback',
        );
        _expectPileupStarts(_pileupAdded(player).single.pcm, const [
          0,
          9253,
          20892,
        ]);
        final segmentsBefore = engine.segments.length;

        await rig.operationHandler.handleOperationEvent(event);
        await _waitForCondition(
          () => engine.segments.length > segmentsBefore,
          reason: 'abandon clip queued',
        );
        engine.segments.last.finish();
        await _waitForCondition(
          () =>
              source.calls == 1 &&
              _pileupAdded(player).length == 2 &&
              rig.machine.currentState is WaitingCallCopy,
          reason: 'replacement round queued',
        );
        expect(source.calls, 1);
        _expectPileupStarts(_pileupAdded(player).last.pcm, const [
          0,
          13323,
          23795,
        ]);
      });
    }

    test('加载中被新题失效的旧请求不会覆盖新题或重复入队', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        gateGroupLoad: Completer<void>(),
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final source = _StaticAnswerSource(_abcAnswer());
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: loader,
        audioPlayer: player,
        answerSource: source,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _waitForCondition(
        () => loader.pieces == 3,
        reason: 'old prefetch is gated',
      );
      engine.segments.single.finish();
      await _waitForCondition(
        () => rig.machine.currentState is WaitingCallCopy,
        reason: 'old round playback waits for the gated prefetch',
      );

      await rig.operationHandler.handleOperationEvent(OperationEvent.cq);
      await _waitForCondition(
        () => engine.segments.length >= 2,
        reason: 'abandon clip queued while old prefetch still gated',
      );
      engine.segments.last.finish();
      await _waitForCondition(
        () => source.calls == 2 && loader.pieces == 6,
        reason: 'new round replaces old request before gate release',
      );

      loader.releaseGroupLoad();
      await _waitForCondition(
        () =>
            rig.machine.currentState is WaitingCallCopy &&
            _pileupAdded(player).isNotEmpty,
        reason: 'new round plays once',
      );

      expect(_pileupPrepared(player), isEmpty);
      expect(player.preparedHits, 0);
      expect(_pileupAdded(player), hasLength(1));
      expect(loader.pieces, 6);
      final gaps = SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 2,
          callsigns: ['K1ABC', 'JA1XYZ', 'DL2DEF'],
        ),
        gapRangeMs: const (min: 350, max: 600),
      );
      _expectPileupStarts(
        _pileupAdded(player).single.pcm,
        _offsetsFromStarts(_startsFromGaps(gaps), 1.08),
      );
    });

    test('暂停保留已完成的预合成，恢复后只消费一次', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        gateGroupLoad: Completer<void>(),
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: loader,
        audioPlayer: player,
        answerSource: _StaticAnswerSource(_abcAnswer()),
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _waitForCondition(
        () => loader.pieces == 3,
        reason: 'prefetch gated before pause',
      );
      rig.handler.pause();
      player.pause();
      loader.releaseGroupLoad();
      await _waitForCondition(
        () => _pileupPrepared(player).isNotEmpty,
        reason: 'prefetch completes while paused',
      );
      expect(player.preparedHits, 0);
      expect(_pileupAdded(player), isEmpty);

      rig.handler.resume();
      player.resume();
      engine.segments.single.finish();
      await _waitForCondition(
        () =>
            rig.machine.currentState is WaitingCallCopy &&
            player.preparedHits == 1,
        reason: 'resumed run consumes prepared audio once',
      );
      expect(_pileupPrepared(player), hasLength(1));
      expect(_pileupAdded(player), isEmpty);
    });

    test('加载中按 Esc 取消后释放门闩不再入队旧混音', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        gateGroupLoad: Completer<void>(),
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _abcWaiting(),
        audioLoader: loader,
        audioPlayer: player,
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      final initialEffects = rig.handler.runEffects(
        initialEffectsFor(rig.machine.currentState),
      );
      await _bounded(loader.groupLoadStarted, 'initial group load to start');
      await rig.operationHandler.handleOperationEvent(OperationEvent.cancel);
      await pumpEventQueue();
      loader.releaseGroupLoad();
      await initialEffects;
      await pumpEventQueue();

      expect(_pileupAdded(player), isEmpty);
      expect(engine.segments, isEmpty);
      expect(rig.machine.currentState, isA<WaitingCallCopy>());
    });

    test('停止时被取消的旧预取释放门闩后不再准备或入队', () async {
      final tone = _testTone();
      final engine = _ControllableAudioEngine();
      final player = _RecordingAudioPlayer(engine: engine);
      await player.startPlay();
      final loader = _PileupPieceLoader(
        gateGroupLoad: Completer<void>(),
        piecesForCallsign: (_) => [Uint8List.fromList(tone)],
      );
      final rig = await _rig(
        initialState: _waitingHisExchange(),
        audioLoader: loader,
        audioPlayer: player,
        answerSource: _StaticAnswerSource(_abcAnswer()),
      );
      addTearDown(() async {
        player.stopPlay();
        await rig.dispose();
      });

      await rig.submit('B100IARU', '59 001');
      await _bounded(
        loader.groupLoadStarted,
        'prefetch to start before dispose',
      );
      rig.handler.dispose();
      loader.releaseGroupLoad();
      await rig.settle(
        reason: 'cancelled prefetch to finish without queueing audio',
      );

      expect(_pileupPrepared(player), isEmpty);
      expect(_pileupAdded(player), isEmpty);
      expect(player.preparedHits, 0);
    });
  });
}

enum _UnmatchedStage { composing, playing, hold }

class _UnmatchedFixture {
  new({
    required this.rig,
    required this.engine,
    required this.player,
    required this.loader,
    required this.scheduler,
    required this.initialHandled,
  });

  final _Rig rig;
  final _ControllableAudioEngine engine;
  final AudioPlayer player;
  final _PileupPieceLoader loader;
  final _ManualTimerScheduler scheduler;
  final bool initialHandled;
}

class _LoaderSetup {
  new({
    required this.rig,
    required this.engine,
    required this.player,
    required this.loader,
    required this.scheduler,
    required this.retryScheduler,
  });

  final _Rig rig;
  final _ControllableAudioEngine engine;
  final AudioPlayer player;
  final _PileupPieceLoader loader;
  final _ManualTimerScheduler scheduler;
  final _ManualTimerScheduler retryScheduler;
}

Future<_UnmatchedFixture> _startUnmatched({
  required _UnmatchedStage stage,
  SingleCallRunState? initial,
  String call = 'W9QQ',
  bool gateGroupLoad = false,
  Duration holdAdvance = const Duration(milliseconds: 499),
}) async {
  final composeGate = stage == _UnmatchedStage.composing
      ? Completer<void>()
      : null;
  final loader = _PileupPieceLoader(
    gateOwnCall: composeGate,
    gateGroupLoad: gateGroupLoad ? Completer<void>() : null,
  );
  final setup = await _rigWithLoader(loader, initial: initial);
  final rig = setup.rig;
  rig.input.onCallEdit(call);
  final handled = await rig.operationHandler.handleOperationEvent(
    OperationEvent.submit,
  );
  await pumpEventQueue();
  switch (stage) {
    case _UnmatchedStage.composing:
      expect(loader.ownCalls, [call]);
      expect(setup.engine.segments, isEmpty);
    case _UnmatchedStage.playing:
      expect(setup.engine.segments, hasLength(1));
      expect(setup.player.isPlaying(), isTrue);
    case _UnmatchedStage.hold:
      expect(setup.engine.segments, hasLength(1));
      setup.engine.segments.single.finish();
      await pumpEventQueue();
      setup.scheduler.advance(holdAdvance);
      await pumpEventQueue();
  }
  return _UnmatchedFixture(
    rig: rig,
    engine: setup.engine,
    player: setup.player,
    loader: loader,
    scheduler: setup.scheduler,
    initialHandled: handled,
  );
}

Future<_LoaderSetup> _rigWithLoader(
  _PileupPieceLoader loader, {
  SingleCallRunState? initial,
  Duration? retryTimeout,
}) async {
  final engine = _ControllableAudioEngine();
  final player = AudioPlayer(engine: engine);
  await player.startPlay();
  final scheduler = _ManualTimerScheduler();
  final retryScheduler = _ManualTimerScheduler();
  final rig = await _rig(
    initialState: initial ?? _waitingCallCopy(),
    audioLoader: loader,
    audioPlayer: player,
    retryTimeout: retryTimeout,
    delayedReplayTimerFactory: scheduler.create,
    retryTimerFactory: retryScheduler.create,
  );
  addTearDown(() async {
    player.stopPlay();
    await rig.dispose();
  });
  return _LoaderSetup(
    rig: rig,
    engine: engine,
    player: player,
    loader: loader,
    scheduler: scheduler,
    retryScheduler: retryScheduler,
  );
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
    required this.tracker,
    required this.postReportTimers,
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
  final _RigTracker tracker;
  final _ManualTimerScheduler postReportTimers;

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

  /// Waits until every effect chain scheduled by a transition has finished.
  ///
  /// Tests that intentionally leave an effect blocked on playback or a manual
  /// timer must await their explicit completion signal instead.
  Future<void> settle({String reason = 'handler effects to finish'}) {
    return tracker.settle(reason: reason);
  }

  /// Registers a bounded wait for the next transition into [T].
  ///
  /// Call before triggering the action so a synchronous transition can never
  /// slip past the waiter.
  Future<void> nextState<T extends SingleCallRunState>({String? reason}) {
    return tracker.nextTransition(
      (transition) => transition.to is T,
      reason: reason ?? 'transition to $T',
    );
  }

  /// Registers a bounded wait for the next transition caused by event [T].
  Future<void> nextEvent<T extends QsoCommand>({String? reason}) {
    return tracker.nextTransition(
      (transition) => transition.event is T,
      reason: reason ?? 'transition for $T',
    );
  }

  /// Waits for the next question draw to reach [count] calls.
  Future<void> waitForAnswerCalls(int count, {String? reason}) {
    return _bounded(
      answers.waitForCalls(count),
      reason ?? 'answer source to be called $count time(s)',
    );
  }

  /// Waits until the 500 ms post-report pause has been armed.
  Future<void> waitForPostReportTimer() {
    return _waitForCondition(
      () => postReportTimers.activeTimers == 1,
      reason: 'post-report pause to be armed',
    );
  }

  /// Advances the manual post-report pause and drains its microtasks.
  Future<void> advancePostReport(Duration duration) async {
    postReportTimers.advance(duration);
    await pumpEventQueue();
  }

  Future<void> dispose() async {
    postReportTimers.cancelAll();
    handler.dispose();
    operationHandler.dispose();
    try {
      await database.close();
    } on Object catch (_) {
      // The failing-insert test closes it early on purpose.
    }
  }
}

class _RigTracker {
  final Set<Future<void>> _pendingEffects = <Future<void>>{};
  final List<_TransitionWaiter> _waiters = <_TransitionWaiter>[];

  void track(Future<void> effect) {
    _pendingEffects.add(effect);
    unawaited(
      effect.then<void>(
        (_) {
          _pendingEffects.remove(effect);
        },
        onError: (Object error, StackTrace stackTrace) {
          _pendingEffects.remove(effect);
        },
      ),
    );
  }

  Future<void> settle({required String reason}) async {
    while (_pendingEffects.isNotEmpty) {
      final pending = List<Future<void>>.of(_pendingEffects);
      await _bounded(Future.wait(pending), reason);
    }
    await pumpEventQueue();
  }

  Future<void> nextTransition(
    bool Function(_RecordedTransition transition) matches, {
    required String reason,
  }) {
    final completer = Completer<void>();
    _waiters.add(_TransitionWaiter(matches, completer));
    return _bounded(completer.future, reason);
  }

  void record(_RecordedTransition transition) {
    for (final waiter in List<_TransitionWaiter>.of(_waiters)) {
      if (!waiter.matches(transition)) {
        continue;
      }
      _waiters.remove(waiter);
      if (!waiter.completer.isCompleted) {
        waiter.completer.complete();
      }
    }
  }
}

class _TransitionWaiter {
  new(this.matches, this.completer);

  final bool Function(_RecordedTransition transition) matches;
  final Completer<void> completer;
}

class _RecordedTransition {
  new(this.event, this.to, this.effects);

  final QsoCommand event;
  final SingleCallRunState to;
  final List<QsoEffect> effects;
}

Future<T> _bounded<T>(Future<T> future, String reason) {
  return future.timeout(
    const Duration(seconds: 2),
    onTimeout: () => fail('timed out waiting for $reason'),
  );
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
  Timer Function(Duration delay, void Function() callback)? retryTimerFactory,
  int audioSeed = 42,
  TrainingDifficulty difficulty = TrainingDifficulty.standard,
}) async {
  final db = database ?? AppDatabase(NativeDatabase.memory());
  final input = ContestInputHandler();
  final settings = AppSettings(
    prefs: await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    ),
  )..stationCallsign = 'A1AAA';

  final transitions = <_RecordedTransition>[];
  final tracker = _RigTracker();
  final postReportTimers = _ManualTimerScheduler();
  late ContestStateChangeHandler handler;
  late ContestOperationEventHandler operationHandler;
  late QsoStateMachine machine;

  void listener(Transition<SingleCallRunState, QsoCommand, List<QsoEffect>> t) {
    if (t is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      final recorded = _RecordedTransition(
        t.event,
        t.to,
        t.sideEffect ?? const [],
      );
      transitions.add(recorded);
      tracker
        ..record(recorded)
        ..track(handler.runEffects(recorded.effects));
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
      timing: (
        replayTimerFactory: delayedReplayTimerFactory,
        retryTimerFactory: retryTimerFactory,
        postReportDelay: postReportTimers.wait,
      ),
      pileup: (
        audioSeed: audioSeed,
        difficulty: difficulty.resolve(TrainingMode.pileup),
      ),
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
    tracker: tracker,
    postReportTimers: postReportTimers,
  );
}

const _e1Calls = ['DO2SBS', 'SQ9MDF', 'DV9KAY', 'KD4JMV'];
const _e1Exchanges = {
  'DO2SBS': '1758',
  'SQ9MDF': '1390',
  'DV9KAY': '2478',
  'KD4JMV': '769',
};
const _e1Accents = {
  'DO2SBS': 'DE',
  'SQ9MDF': 'UK',
  'DV9KAY': 'RU',
  'KD4JMV': 'US',
};

WaitingCallCopy _e1Waiting() => WaitingCallCopy(
  copied: const QsoPair(call: 'DO2SBS', exchange: '1758'),
  pileup: const PileupRound(
    callsigns: _e1Calls,
    exchanges: _e1Exchanges,
    accents: _e1Accents,
  ),
);

const _e2Calls = ['OO4P', 'K4JH', 'P3Z', 'K8LS'];
const _e2Exchanges = {
  'OO4P': '1104',
  'K4JH': '442',
  'P3Z': '1622',
  'K8LS': '1782',
};
const _e2Accents = {'OO4P': 'US', 'K4JH': 'JP', 'P3Z': 'UK', 'K8LS': 'DE'};

WaitingCallCopy _e2Waiting() => WaitingCallCopy(
  copied: const QsoPair(call: 'OO4P', exchange: '1104'),
  pileup: const PileupRound(
    callsigns: _e2Calls,
    exchanges: _e2Exchanges,
    accents: _e2Accents,
  ),
);

HeRepeatingCall _heRepeating() => HeRepeatingCall(
  copied: const QsoPair(call: 'AB4LD', exchange: '208'),
  lastSentCall: 'AB4LD',
  pileup: const PileupRound(
    callsigns: ['AB4LD', '2M0NZB', 'K7ZZ', 'WW7XX'],
    exchanges: {'AB4LD': '208', '2M0NZB': '519', 'K7ZZ': '104', 'WW7XX': '882'},
    accents: {'AB4LD': 'US', '2M0NZB': 'UK', 'K7ZZ': 'US', 'WW7XX': 'US'},
  ),
  accentDir: 'US',
);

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
  final List<({int count, Completer<void> completer})> _callWaiters = [];

  /// Completes when [generateAnswer] has been called at least [count] times.
  Future<void> waitForCalls(int count) {
    if (calls >= count) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _callWaiters.add((count: count, completer: completer));
    return completer.future;
  }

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
    for (final waiter in List.of(_callWaiters)) {
      if (calls >= waiter.count) {
        _callWaiters.remove(waiter);
        if (!waiter.completer.isCompleted) {
          waiter.completer.complete();
        }
      }
    }
    return _answers[calls];
  }
}

/// Returns no asset bytes: audio is presentation only, and an empty buffer is
/// dropped by [AudioPlayer] before it reaches any engine.
class _SilentAudioLoader extends AudioLoader {
  new() : super(primeAssetIndex: false);

  @override
  Future<void> warmUp(AudioWarmUpRequest request) async {}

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
  int _created = 0;

  int get activeTimers => _timers.where((timer) => timer.isActive).length;
  int get createdCount => _created;

  Timer create(Duration delay, void Function() callback) {
    final timer = _ManualTimer(delay, callback);
    _timers.add(timer);
    _created++;
    return timer;
  }

  /// Completes when the next timer created by this scheduler reaches its delay.
  Future<void> wait(Duration delay) {
    final completer = Completer<void>();
    create(delay, () {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });
    return completer.future;
  }

  void cancelAll() {
    for (final timer in _timers) {
      timer.cancel();
    }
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

/// Records and synthesises every clip used by the unmatched readback tests.
///
/// Non-empty PCM is required because [AudioPlayer] drops empty buffers before
/// any segment is created. Optional gates reproduce a composition or network
/// load that is still in flight when the operator acts.
class _PileupPieceLoader extends _SilentAudioLoader {
  new({
    this.gateOwnCall,
    this.gateGroupLoad,
    this.piecesForCallsign,
    this.loadedAudio,
  });

  final Completer<void> _groupLoadStarted = Completer<void>();
  Future<void> get groupLoadStarted => _groupLoadStarted.future;

  final Completer<void>? gateOwnCall;
  final Completer<void>? gateGroupLoad;
  final List<Uint8List> Function(CallsignPayload payload)? piecesForCallsign;
  final Uint8List? loadedAudio;
  bool failOwnCall = false;
  bool emptyOwnCall = false;
  bool failGroupPieces = false;

  int pieces = 0;
  final List<String> ownCalls = <String>[];
  final List<String> pieceCalls = <String>[];
  final List<String> pieceAccents = <String>[];
  bool _ownCallGateUsed = false;

  void releaseOwnCall() {
    final gate = gateOwnCall;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  void releaseGroupLoad() {
    final gate = gateGroupLoad;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    if (audioPayload is CallsignPayload) {
      ownCalls.add(audioPayload.callsign);
      if (!_ownCallGateUsed && gateOwnCall != null) {
        _ownCallGateUsed = true;
        await gateOwnCall!.future;
      }
      if (failOwnCall) {
        throw StateError('own call load failed');
      }
      if (emptyOwnCall) {
        return Uint8List(0);
      }
    }
    if (loadedAudio != null) {
      return Uint8List.fromList(loadedAudio!);
    }
    return Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]);
  }

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    pieces++;
    pieceCalls.add(callsignPayload.callsign);
    pieceAccents.add(accentDir);
    if (gateGroupLoad != null && !_groupLoadStarted.isCompleted) {
      _groupLoadStarted.complete();
    }
    if (gateGroupLoad != null && !gateGroupLoad!.isCompleted) {
      await gateGroupLoad!.future;
    }
    if (failGroupPieces) {
      throw StateError('pile-up piece load failed');
    }
    final custom = piecesForCallsign;
    if (custom != null) {
      return custom(callsignPayload);
    }
    return List<Uint8List>.generate(
      callsignPayload.callsign.length,
      (_) => Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]),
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
  new() : super(primeAssetIndex: false);

  @override
  Future<void> warmUp(AudioWarmUpRequest request) async {}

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
  final Completer<void> _started = Completer<void>();

  Future<void> get started => _started.future;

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
    if (!_started.isCompleted) {
      _started.complete();
    }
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
    return Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]);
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

const _abcCalls = ['K1ABC', 'JA1XYZ', 'DL2DEF'];

ContestAnswer _abcAnswer() => ContestAnswer(
  callSign: 'K1ABC',
  exchange: '59 001',
  pileup: const PileupRound(
    callsigns: _abcCalls,
    exchanges: {'K1ABC': '59 001', 'JA1XYZ': '59 002', 'DL2DEF': '59 003'},
  ),
  mode: TrainingMode.pileup,
);

WaitingCallCopy _abcWaiting() => WaitingCallCopy(
  copied: const QsoPair(call: 'K1ABC', exchange: '59 001'),
  pileup: const PileupRound(
    callsigns: _abcCalls,
    exchanges: {'K1ABC': '59 001', 'JA1XYZ': '59 002', 'DL2DEF': '59 003'},
    accents: {'K1ABC': 'US', 'JA1XYZ': 'JP', 'DL2DEF': 'DE'},
  ),
);

WaitingCallCopy _zzWaiting() => WaitingCallCopy(
  copied: const QsoPair(call: 'AB4LD', exchange: '208'),
  pileup: const PileupRound(
    callsigns: ['AB4LD', '2M0NZB', 'K7ZZ', 'W7ZZ'],
    exchanges: {'AB4LD': '208', '2M0NZB': '519', 'K7ZZ': '104', 'W7ZZ': '305'},
    accents: {'AB4LD': 'US', '2M0NZB': 'UK', 'K7ZZ': 'US', 'W7ZZ': 'US'},
  ),
);

Uint8List _testTone({int samples = 2400, double frequency = 700}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(
      index * 2,
      (sin(2 * pi * frequency * index / 24000) * 8000).round(),
      Endian.little,
    );
  }
  return bytes;
}

List<int> _startsFromGaps(List<int> gaps) {
  final starts = <int>[0];
  for (final gap in gaps) {
    starts.add(starts.last + gap);
  }
  return starts;
}

List<int> _offsetsFromStarts(List<int> starts, double rate) => [
  for (final start in starts) (start * 24 * rate).round(),
];

class _RecordedAudio {
  new({
    required this.pcm,
    required this.isMyAudio,
    required this.isLevelNormalized,
    required this.isQsbApplied,
    this.key,
  });

  final Object? key;
  final Uint8List pcm;
  final bool isMyAudio;
  final bool isLevelNormalized;
  final bool isQsbApplied;
}

class _RecordingAudioPlayer extends AudioPlayer {
  new({required AudioEngine engine}) : super(engine: engine);

  final List<_RecordedAudio> preparedCalls = <_RecordedAudio>[];
  final List<_RecordedAudio> addedCalls = <_RecordedAudio>[];
  int preparedHits = 0;
  bool failPrepare = false;

  @override
  bool prepareNextAudio(
    Uint8List pcmData, {
    required Object key,
    AudioClipOptions clip = const AudioClipOptions(),
  }) {
    preparedCalls.add(
      _RecordedAudio(
        key: key,
        pcm: Uint8List.fromList(pcmData),
        isMyAudio: clip.isMyAudio,
        isLevelNormalized: clip.isLevelNormalized,
        isQsbApplied: clip.isQsbApplied,
      ),
    );
    if (failPrepare) {
      return false;
    }
    return super.prepareNextAudio(pcmData, key: key, clip: clip);
  }

  @override
  bool addPreparedAudio(Object key) {
    final used = super.addPreparedAudio(key);
    if (used) {
      preparedHits++;
    }
    return used;
  }

  @override
  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    AudioClipOptions clip = const AudioClipOptions(),
    int? loadMs,
  }) {
    addedCalls.add(
      _RecordedAudio(
        pcm: Uint8List.fromList(pcmData),
        isMyAudio: clip.isMyAudio,
        isLevelNormalized: clip.isLevelNormalized,
        isQsbApplied: clip.isQsbApplied,
      ),
    );
    super.addAudioData(
      pcmData,
      isResetCurrentStream: isResetCurrentStream,
      clip: clip,
      loadMs: loadMs,
    );
  }
}

List<_RecordedAudio> _pileupPrepared(_RecordingAudioPlayer player) => [
  for (final entry in player.preparedCalls)
    if (entry.isLevelNormalized && entry.isQsbApplied) entry,
];

List<_RecordedAudio> _pileupAdded(_RecordingAudioPlayer player) => [
  for (final entry in player.addedCalls)
    if (entry.isLevelNormalized && entry.isQsbApplied) entry,
];

Future<void> _waitForCondition(
  bool Function() condition, {
  required String reason,
}) async {
  for (var attempt = 0; attempt < 400; attempt++) {
    if (condition()) {
      return;
    }
    await pumpEventQueue();
    if (condition()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('timed out waiting for $reason');
}

void _expectPileupStarts(Uint8List pcm, List<int> offsets) {
  const stationSamples = 2400;
  const fadeSamples = 360;
  expect(offsets.first, 0);
  expect(
    pcm.length ~/ 2,
    greaterThan(offsets.last + fadeSamples + 900),
    reason: 'mix must include the last station tail',
  );
  expect(
    _rmsInRange(pcm, fadeSamples, fadeSamples + 800),
    greaterThan(0.005),
    reason: 'target starts immediately at sample 0',
  );
  for (var index = 1; index < offsets.length; index++) {
    final offset = offsets[index];
    final silentStart = offsets[index - 1] + stationSamples + 40;
    final silentEnd = offset - 40;
    if (silentEnd > silentStart) {
      expect(
        _maxAbsInRange(pcm, silentStart, silentEnd),
        0,
        reason: 'silence before station $index offset $offset',
      );
    }
    expect(
      _rmsInRange(pcm, offset + fadeSamples, offset + fadeSamples + 800),
      greaterThan(0.005),
      reason: 'energy after station $index offset $offset',
    );
  }
}

void _expectPileupTail(Uint8List pcm, int lastOffset) {
  final samples = pcm.length ~/ 2;
  expect(samples, greaterThanOrEqualTo(lastOffset + 2200));
  final end = samples - 365;
  final start = max(lastOffset + 400, end - 800);
  expect(end - start, greaterThan(100));
  expect(_rmsInRange(pcm, start, end), greaterThan(0.005));
}

int _maxAbsInRange(Uint8List pcm, int start, int end) {
  final data = ByteData.sublistView(pcm);
  var peak = 0;
  for (var index = start; index < end; index++) {
    peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
  }
  return peak;
}

double _rmsInRange(Uint8List pcm, int start, int end) {
  final data = ByteData.sublistView(pcm);
  var sumSquares = 0.0;
  for (var index = start; index < end; index++) {
    final value = data.getInt16(index * 2, Endian.little) / 32768.0;
    sumSquares += value * value;
  }
  return sqrt(sumSquares / (end - start));
}

// endregion
