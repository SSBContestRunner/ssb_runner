// `Retry` also exists in test_api; hide it so the state machine's event wins.
import 'package:flutter_test/flutter_test.dart' hide Retry;
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';

void main() {
  group('HeRepeatCorrectCallAnswer 收到 SubmitCall', () {
    test('只抄到对方呼号前缀时，继续重放呼号', () {
      // 2 字母 -> 删到 1 字母，仍然满足 startsWith，对方应再次重放。
      final machine = _machineInRepeatState('B100IARU', submitCall: 'B10');

      final toState = machine.transition(SubmitCall(call: 'B'));

      expect(toState, isA<HeRepeatCorrectCallAnswer>());
    });

    test('抄全呼号后进入索要交换信息阶段', () {
      final machine = _machineInRepeatState('B100IARU', submitCall: 'B10');

      final toState = machine.transition(SubmitCall(call: 'B100IARU'));

      expect(toState, isA<HeAskForExchange>());
    });

    test('抄错且差异超过阈值时回到重发，仍保留堆叠与音频', () {
      final machine = _machineInRepeatState(
        'B100IARU',
        submitCall: 'B10',
        pileupCallsigns: ['B100IARU', 'K1ABC', 'N0XYZ'],
      );

      final toState = machine.transition(SubmitCall(call: 'X9ZZZZ'));

      expect(toState, isA<WaitingSubmitCall>());
      final waiting = toState as WaitingSubmitCall;
      expect(waiting.pileupCallsigns, ['B100IARU', 'K1ABC', 'N0XYZ']);
      expect(waiting.audioPlayType, isNot(isA<NoPlay>()));
      expect(waiting.audioPlayType, isA<PlayPileup>());
    });
  });

  group('WaitingSubmitCall 抄错呼号', () {
    test('差异超过阈值时回到重发，不再静音', () {
      final machine = _machineInWaitingSubmitCall(pileupCallsigns: _pileup);

      final toState = machine.transition(SubmitCall(call: 'X9ZZZZ'));

      expect(toState, isA<WaitingSubmitCall>());
      final waiting = toState as WaitingSubmitCall;
      expect(waiting.pileupCallsigns, _pileup);
      expect(waiting.audioPlayType, isA<PlayPileup>());
    });

    test('重试重建默认音频，能从静音状态恢复', () {
      // 模拟历史遗留的坏状态：本轮音频已被 NoPlay 覆盖。
      final machine = _machineInWaitingSubmitCall(
        pileupCallsigns: _pileup,
        audioPlayType: NoPlay(),
      );

      final toState = machine.transition(Retry());

      expect(toState, isA<WaitingSubmitCall>());
      expect((toState as WaitingSubmitCall).audioPlayType, isA<PlayPileup>());
    });

    test('只有一台时重试重放该台呼号', () {
      final machine = _machineInWaitingSubmitCall();

      final toState = machine.transition(Retry());

      expect(toState, isA<WaitingSubmitCall>());
      final waiting = toState as WaitingSubmitCall;
      expect(waiting.audioPlayType, isA<PlayCall>());
      expect((waiting.audioPlayType as PlayCall).callToPlay, 'B100IARU');
    });
  });

  group('Pile-up 选台与目标切换', () {
    const pileup = ['AB4LD', '2M0NZB', 'K7ZZ', 'WW7XX'];
    const exchanges = {
      'AB4LD': '208',
      '2M0NZB': '519',
      'K7ZZ': '104',
      'WW7XX': '882',
    };
    const accents = {
      'AB4LD': 'US',
      '2M0NZB': 'UK',
      'K7ZZ': 'JP',
      'WW7XX': 'RU',
    };

    StateMachine<SingleCallRunState, SingleCallRunEvent, Null> pileupMachine({
      List<String> calls = pileup,
      Map<String, String> exchs = exchanges,
      Map<String, String> accs = accents,
    }) {
      return initSingleCallRunStateMachine(
        initialState: WaitingSubmitCall(
          currentCallAnswer: calls.first,
          currentExchangeAnswer: exchs[calls.first] ?? '208',
          pileupCallsigns: calls,
          pileupExchanges: exchs,
          pileupAccents: accs,
        ),
        transitionListener: (_) {},
      );
    }

    test('Enter 输入非主音部分后缀（ZB）切换到对应台（2M0NZB）并沿用其序号与口音', () {
      final machine = pileupMachine();

      final report =
          machine.transition(
                SubmitCallAndHisExchange(
                  call: 'ZB',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as ReportMyExchange;
      expect(report.currentCallAnswer, '2M0NZB');
      expect(report.currentExchangeAnswer, '519');
      expect(report.submitCall, 'ZB');
      expect(report.accentDir, 'UK');

      final waitingExch =
          machine.transition(ReceiveExchange()) as WaitingSubmitMyExchange;
      expect(waitingExch.currentCallAnswer, '2M0NZB');
      expect(waitingExch.currentExchangeAnswer, '519');
      expect(waitingExch.accentDir, 'UK');
      expect(waitingExch.audioPlayType, isA<PlayCallExchange>());
      final reply = waitingExch.audioPlayType as PlayCallExchange;
      expect(reply.call, '2M0NZB');
      expect(reply.exchangeToPlay, '519');
      expect(reply.isMe, isFalse);

      final end =
          machine.transition(SubmitMyExchange(exchange: '519', call: '2M0NZB'))
              as QsoEnd;
      expect(end.currentCallAnswer, '2M0NZB');
      expect(end.currentExchangeAnswer, '519');
      expect(end.correctedCall, '2M0NZB');
      expect(end.accentDir, 'UK');
    });

    test('Enter 输入存在多台歧义时留在 WaitingSubmitCall 仅重放匹配子集，Retry 恢复全台', () {
      final machine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );

      final narrowed =
          machine.transition(
                SubmitCallAndHisExchange(
                  call: 'ZZ',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as WaitingSubmitCall;
      expect(narrowed.audioPlayType, isA<PlayPileup>());
      expect((narrowed.audioPlayType as PlayPileup).calls, ['K7ZZ', 'W7ZZ']);
      expect(narrowed.pileupCallsigns, ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX']);

      final retried = machine.transition(Retry()) as WaitingSubmitCall;
      expect((retried.audioPlayType as PlayPileup).calls, [
        'AB4LD',
        'K7ZZ',
        'W7ZZ',
        'WW7XX',
      ]);
    });

    test('Enter 完全不匹配任何台时沿用主音继续进入发报告（规则 3.A）', () {
      final machine = pileupMachine();

      final report =
          machine.transition(
                SubmitCallAndHisExchange(
                  call: 'X9ZZZZ',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as ReportMyExchange;
      expect(report.currentCallAnswer, 'AB4LD');
      expect(report.currentExchangeAnswer, '208');
      expect(report.accentDir, 'US');
    });

    test('F5 输入非主音部分后缀拉出该台单独重呼，再补全继续推进', () {
      final machine = pileupMachine();

      final repeat =
          machine.transition(SubmitCall(call: 'ZB'))
              as HeRepeatCorrectCallAnswer;
      expect(repeat.currentCallAnswer, '2M0NZB');
      expect(repeat.currentExchangeAnswer, '519');
      expect(repeat.accentDir, 'UK');

      // Re-submitting another suffix slice keeps the pulled station focused.
      final repeatAgain =
          machine.transition(SubmitCall(call: 'NZB'))
              as HeRepeatCorrectCallAnswer;
      expect(repeatAgain.currentCallAnswer, '2M0NZB');

      final ask =
          machine.transition(SubmitCall(call: '2M0NZB')) as HeAskForExchange;
      expect(ask.currentCallAnswer, '2M0NZB');
      expect(ask.currentExchangeAnswer, '519');
      expect(ask.accentDir, 'UK');
    });

    test('F5 输入歧义部分内容时仅重放匹配子集', () {
      final machine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );

      final narrowed =
          machine.transition(SubmitCall(call: 'ZZ')) as WaitingSubmitCall;
      expect((narrowed.audioPlayType as PlayPileup).calls, ['K7ZZ', 'W7ZZ']);
    });

    test('旧录制无 pileupExchanges 时降级为仅主音可选', () {
      final machine = pileupMachine(exchs: const {});

      final report =
          machine.transition(
                SubmitCallAndHisExchange(
                  call: 'ZB',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as ReportMyExchange;
      expect(report.currentCallAnswer, 'AB4LD');
      expect(report.currentExchangeAnswer, '208');
    });

    test('HeRepeatCorrectCallAnswer 锁在 4 位呼号时，F5/Enter 输另一台后缀可切台', () {
      final f5Machine = pileupMachine();
      final pulled =
          f5Machine.transition(SubmitCall(call: 'ZZ'))
              as HeRepeatCorrectCallAnswer;
      expect(pulled.currentCallAnswer, 'K7ZZ');

      // ZB shares 'Z' with K7ZZ (mismatch == 3), must still switch to 2M0NZB.
      final switchedF5 =
          f5Machine.transition(SubmitCall(call: 'ZB'))
              as HeRepeatCorrectCallAnswer;
      expect(switchedF5.currentCallAnswer, '2M0NZB');
      expect(switchedF5.currentExchangeAnswer, '519');
      expect(switchedF5.accentDir, 'UK');

      final enterMachine = pileupMachine();
      enterMachine.transition(SubmitCall(call: 'ZZ'));
      final switchedEnter =
          enterMachine.transition(
                SubmitCallAndHisExchange(
                  call: 'ZB',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as ReportMyExchange;
      expect(switchedEnter.currentCallAnswer, '2M0NZB');
      expect(switchedEnter.currentExchangeAnswer, '519');
      expect(switchedEnter.accentDir, 'UK');
    });

    test('HeRepeatCorrectCallAnswer 按 Enter 输入歧义后缀时回到子集重放', () {
      final machine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );
      machine.transition(SubmitCall(call: 'LD'));

      final narrowed =
          machine.transition(
                SubmitCallAndHisExchange(
                  call: 'ZZ',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as WaitingSubmitCall;
      expect(narrowed.narrowedCallsigns, ['K7ZZ', 'W7ZZ']);
      expect((narrowed.audioPlayType as PlayPileup).calls, ['K7ZZ', 'W7ZZ']);
    });

    test('歧义收敛后优先在子集内二次匹配，静默台不干扰，Retry 恢复全台', () {
      final machine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );

      final narrowed =
          machine.transition(SubmitCall(call: 'ZZ')) as WaitingSubmitCall;
      expect(narrowed.narrowedCallsigns, ['K7ZZ', 'W7ZZ']);

      // W7 matches W7ZZ uniquely inside the narrowed subset despite silent WW7XX.
      final selected =
          machine.transition(
                SubmitCallAndHisExchange(
                  call: 'W7',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as ReportMyExchange;
      expect(selected.currentCallAnswer, 'W7ZZ');
      expect(selected.currentExchangeAnswer, '305');
      expect(selected.accentDir, 'UK');

      // Single-char disambiguation also works inside the narrowed subset.
      final singleCharMachine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );
      singleCharMachine.transition(SubmitCall(call: 'ZZ'));
      final pulledW =
          singleCharMachine.transition(SubmitCall(call: 'W'))
              as HeRepeatCorrectCallAnswer;
      expect(pulledW.currentCallAnswer, 'W7ZZ');

      // Submitting a caller outside the narrowed subset still falls back to all.
      final fallbackMachine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );
      fallbackMachine.transition(SubmitCall(call: 'ZZ'));
      final switchedOut =
          fallbackMachine.transition(SubmitCall(call: 'LD'))
              as HeRepeatCorrectCallAnswer;
      expect(switchedOut.currentCallAnswer, 'AB4LD');

      // Retry clears narrowing and restores full pile-up.
      final retryMachine = pileupMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchs: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accs: const {'AB4LD': 'US', 'K7ZZ': 'JP', 'W7ZZ': 'UK', 'WW7XX': 'RU'},
      );
      retryMachine.transition(SubmitCall(call: 'ZZ'));
      final restored = retryMachine.transition(Retry()) as WaitingSubmitCall;
      expect(restored.narrowedCallsigns, isNull);
      expect((restored.audioPlayType as PlayPileup).calls, [
        'AB4LD',
        'K7ZZ',
        'W7ZZ',
        'WW7XX',
      ]);
    });

    test('单字母真实后缀（S50P -> P）在 Enter 与 F5 下均能精准选中该台', () {
      final enterMachine = pileupMachine(
        calls: const ['UR3RAA', 'PY2PIC', 'S50P', 'KA2LIM'],
        exchs: const {
          'UR3RAA': '101',
          'PY2PIC': '202',
          'S50P': '303',
          'KA2LIM': '404',
        },
        accs: const {
          'UR3RAA': 'RU',
          'PY2PIC': 'US',
          'S50P': 'UK',
          'KA2LIM': 'JP',
        },
      );
      final report =
          enterMachine.transition(
                SubmitCallAndHisExchange(
                  call: 'P',
                  myExchange: '008',
                  isOperateInput: true,
                ),
              )
              as ReportMyExchange;
      expect(report.currentCallAnswer, 'S50P');
      expect(report.currentExchangeAnswer, '303');
      expect(report.accentDir, 'UK');

      final f5Machine = pileupMachine(
        calls: const ['UR3RAA', 'PY2PIC', 'S50P', 'KA2LIM'],
        exchs: const {
          'UR3RAA': '101',
          'PY2PIC': '202',
          'S50P': '303',
          'KA2LIM': '404',
        },
        accs: const {
          'UR3RAA': 'RU',
          'PY2PIC': 'US',
          'S50P': 'UK',
          'KA2LIM': 'JP',
        },
      );
      final repeat =
          f5Machine.transition(SubmitCall(call: 'P'))
              as HeRepeatCorrectCallAnswer;
      expect(repeat.currentCallAnswer, 'S50P');
      expect(repeat.currentExchangeAnswer, '303');
      expect(repeat.accentDir, 'UK');
    });
  });

  group('ReportMyExchange 收到 ReceiveExchange', () {
    test('抄错呼号且差异超过阈值时，序号阶段仍重放呼号与序号', () {
      final machine = _machineInReportMyExchange(submitCall: 'X9ZZZZ');

      final toState = machine.transition(ReceiveExchange());

      expect(toState, isA<WaitingSubmitMyExchange>());
      final waiting = toState as WaitingSubmitMyExchange;
      expect(waiting.audioPlayType, isA<PlayCallExchange>());
      final audio = waiting.audioPlayType as PlayCallExchange;
      expect(audio.call, 'B100IARU');
      expect(audio.exchangeToPlay, '59 001');
      expect(audio.isMe, isFalse);
    });
  });

  group('WaitingSubmitMyExchange 录入序号阶段提交', () {
    test('在录入序号阶段更正呼号时，签字前带上更正后的呼号', () {
      // 先前发错呼号（B10）给了信号报告，进入录入序号阶段后才改成正确呼号。
      final machine = _machineInSubmitExchangeState(submitCall: 'B10');

      final toState = machine.transition(
        SubmitMyExchange(exchange: '59 001', call: 'B100IARU'),
      );

      expect(toState, isA<QsoEnd>());
      expect((toState as QsoEnd).correctedCall, 'B100IARU');
    });

    test('呼号未改动时不朗读更正呼号', () {
      final machine = _machineInSubmitExchangeState(submitCall: 'B100IARU');

      final toState = machine.transition(
        SubmitMyExchange(exchange: '59 001', call: 'B100IARU'),
      );

      expect(toState, isA<QsoEnd>());
      expect((toState as QsoEnd).correctedCall, isNull);
    });

    test('收到 Retry 原地重播他的序号', () {
      final machine = initSingleCallRunStateMachine(
        initialState: WaitingSubmitMyExchange(
          currentCallAnswer: 'B100IARU',
          currentExchangeAnswer: '59 001',
          submitCall: 'B100IARU',
          audioPlayType: PlayExchange(exchange: '59 001', isMe: false),
          isOperateInput: false,
        ),
        transitionListener: (_) {},
      );

      final toState = machine.transition(Retry());

      expect(toState, isA<WaitingSubmitMyExchange>());
      final waiting = toState as WaitingSubmitMyExchange;
      expect(waiting.audioPlayType, isA<PlayExchange>());
      expect((waiting.audioPlayType as PlayExchange).isMe, isFalse);
    });
  });

  group('在途 QSO 放弃本轮', () {
    test('HeAskForExchange 收到 Retry 仍原地重播我的呼号', () {
      final machine = _machineInHeAskForExchange();

      final toState = machine.transition(Retry());

      expect(toState, isA<HeAskForExchange>());
      expect((toState as HeAskForExchange).isPlayMyCall, isTrue);
    });

    test('HeAskForExchange 收到 AbandonQso：换新题并回到等待提交呼号', () {
      final machine = _machineInHeAskForExchange();

      final toState = machine.transition(
        AbandonQso(
          nextCallAnswer: 'C3CCC',
          nextExchangeAnswer: '59 002',
          pileupCallsigns: const ['C3CCC'],
        ),
      );

      expect(toState, isA<WaitingSubmitCall>());
      final waiting = toState as WaitingSubmitCall;
      expect(waiting.currentCallAnswer, 'C3CCC');
      expect(waiting.currentExchangeAnswer, '59 002');
      expect(waiting.audioPlayType, isA<PlayCall>());
    });

    test('HeAskForExchange 收到 SubmitHisExchange：进入发送我的序号阶段', () {
      final machine = _machineInHeAskForExchange(submitCall: 'B10');

      final toState = machine.transition(SubmitHisExchange(exchange: '59 001'));

      expect(toState, isA<WaitingSubmitMyExchange>());
      expect((toState as WaitingSubmitMyExchange).submitCall, 'B10');
    });

    test('WaitingSubmitMyExchange 收到 AbandonQso：换新题', () {
      final machine = _machineInSubmitExchangeState(submitCall: 'B100IARU');

      final toState = machine.transition(
        AbandonQso(nextCallAnswer: 'C3CCC', nextExchangeAnswer: '59 002'),
      );

      expect(toState, isA<WaitingSubmitCall>());
      expect((toState as WaitingSubmitCall).currentCallAnswer, 'C3CCC');
    });

    test('HeRepeatCorrectCallAnswer 收到 AbandonQso：换新题', () {
      final machine = _machineInRepeatState('B100IARU', submitCall: 'B10');

      final toState = machine.transition(
        AbandonQso(nextCallAnswer: 'C3CCC', nextExchangeAnswer: '59 002'),
      );

      expect(toState, isA<WaitingSubmitCall>());
      expect((toState as WaitingSubmitCall).currentCallAnswer, 'C3CCC');
    });

    test('WaitingSubmitCall 收到 AbandonQso：整批换题并清除收敛', () {
      final machine = initSingleCallRunStateMachine(
        initialState: WaitingSubmitCall(
          currentCallAnswer: 'AB4LD',
          currentExchangeAnswer: '208',
          pileupCallsigns: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
          pileupExchanges: const {
            'AB4LD': '208',
            'K7ZZ': '104',
            'W7ZZ': '305',
            'WW7XX': '882',
          },
        ),
        transitionListener: (_) {},
      );
      machine.transition(SubmitCall(call: 'ZZ'));
      final narrowed = machine.currentState as WaitingSubmitCall;
      expect(narrowed.narrowedCallsigns, isNotNull);

      final toState = machine.transition(
        AbandonQso(
          nextCallAnswer: 'C3CCC',
          nextExchangeAnswer: '59 002',
          pileupCallsigns: const ['C3CCC', 'D4DDD'],
        ),
      );

      expect(toState, isA<WaitingSubmitCall>());
      final replaced = toState as WaitingSubmitCall;
      expect(replaced.currentCallAnswer, 'C3CCC');
      expect(replaced.pileupCallsigns, ['C3CCC', 'D4DDD']);
      expect(replaced.narrowedCallsigns, isNull);
      expect(replaced.audioPlayType, isA<PlayPileup>());
    });
  });

  group('F8 NO COPY 换题', () {
    test('WaitingSubmitCall 收到 NoCopy：换题并回到等待提交呼号', () {
      final machine = _machineInWaitingSubmitCall(pileupCallsigns: _pileup);

      final toState = machine.transition(
        NoCopy(nextCallAnswer: 'C3CCC', nextExchangeAnswer: '59 002'),
      );

      expect(toState, isA<WaitingSubmitCall>());
      final waiting = toState as WaitingSubmitCall;
      expect(waiting.currentCallAnswer, 'C3CCC');
      expect(waiting.currentExchangeAnswer, '59 002');
      expect(waiting.pileupCallsigns, isEmpty);
    });

    test('五个 Run/Pile-up 活跃状态都处理 NoCopy', () {
      final machines = [
        (
          'WaitingSubmitCall',
          _machineInWaitingSubmitCall(pileupCallsigns: _pileup),
        ),
        (
          'HeRepeatCorrectCallAnswer',
          _machineInRepeatState('B100IARU', submitCall: 'B10'),
        ),
        ('HeAskForExchange', _machineInHeAskForExchange()),
        (
          'WaitingSubmitMyExchange',
          _machineInSubmitExchangeState(submitCall: 'B100IARU'),
        ),
        ('ReportMyExchange', _machineInReportMyExchange()),
      ];

      for (final (label, machine) in machines) {
        final toState = machine.transition(
          NoCopy(nextCallAnswer: 'C3CCC', nextExchangeAnswer: '59 002'),
        );
        expect(toState, isA<WaitingSubmitCall>(), reason: label);
        expect(
          (toState as WaitingSubmitCall).currentCallAnswer,
          'C3CCC',
          reason: label,
        );
      }
    });

    test('QsoEnd 不处理 NoCopy，已提交的 QSO 不受影响', () {
      final machine = initSingleCallRunStateMachine(
        initialState: QsoEnd(
          currentCallAnswer: 'B100IARU',
          currentExchangeAnswer: '59 001',
          submitCall: 'B100IARU',
          submitExchange: '59 001',
        ),
        transitionListener: (_) {},
      );
      final before = machine.currentState;

      final toState = machine.transition(
        NoCopy(nextCallAnswer: 'C3CCC', nextExchangeAnswer: '59 002'),
      );

      expect(toState, isNull);
      expect(machine.currentState, same(before));
    });

    test('S&P 两个活跃状态收到 NoCopy：切换到下一位 CQ 主叫台', () {
      for (final machine
          in <StateMachine<SingleCallRunState, SingleCallRunEvent, Null>>[
            _spMachine(),
            _spMachine()..transition(SpPounce()),
          ]) {
        final toState = machine.transition(
          NoCopy(nextCallAnswer: 'B2BBB', nextExchangeAnswer: '002'),
        );
        expect(toState, isA<SpListeningCq>());
        final listening = toState as SpListeningCq;
        expect(listening.currentCallAnswer, 'B2BBB');
        expect(listening.currentExchangeAnswer, '002');
      }
    });

    test('SpQsoEnd 不处理 NoCopy', () {
      final machine = _spMachine();
      machine.transition(SpPounce());
      machine.transition(
        SpSubmitHisExchange(exchange: '007', myExchange: '001'),
      );
      final before = machine.currentState;

      final toState = machine.transition(
        NoCopy(nextCallAnswer: 'B2BBB', nextExchangeAnswer: '002'),
      );

      expect(toState, isNull);
      expect(machine.currentState, same(before));
    });
  });

  group('S&P 状态机', () {
    test('第 1 次回车发送本台呼号并等待对方回应', () {
      final machine = _spMachine();

      final toState = machine.transition(SpPounce());

      expect(toState, isA<SpWaitingHisExchange>());
      expect((toState as SpWaitingHisExchange).currentCallAnswer, 'A1AAA');
    });

    test('第 2 次回车直接落库，不存在第三个等待确认的状态', () {
      final machine = _spMachine();
      machine.transition(SpPounce());

      final toState = machine.transition(
        SpSubmitHisExchange(exchange: '007', myExchange: '001'),
      );

      expect(toState, isA<SpQsoEnd>());
      final qsoEnd = toState as SpQsoEnd;
      expect(qsoEnd.currentExchangeAnswer, '007');
      expect(qsoEnd.myExchange, '001');
    });

    test('对方 TU 播完后自动回到下一台 CQ', () {
      final machine = _spMachine();
      machine.transition(SpPounce());
      machine.transition(
        SpSubmitHisExchange(exchange: '007', myExchange: '001'),
      );

      final next = machine.transition(
        NextCall(callAnswer: 'B2BBB', exchangeAnswer: '002'),
      );

      expect(next, isA<SpListeningCq>());
      expect((next as SpListeningCq).currentCallAnswer, 'B2BBB');
    });

    test('未抄到序号时回车重听，不进入签字', () {
      final machine = _spMachine();
      machine.transition(SpPounce());

      final toState = machine.transition(Retry());

      expect(toState, isA<SpWaitingHisExchange>());
    });
  });
}

const _pileup = ['B100IARU', 'K1ABC', 'N0XYZ'];

StateMachine<SingleCallRunState, SingleCallRunEvent, Null> _spMachine() {
  return initSearchAndPounceRunStateMachine(
    initialState: SpListeningCq(
      currentCallAnswer: 'A1AAA',
      currentExchangeAnswer: '007',
    ),
    transitionListener: (_) {},
  );
}

StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
_machineInRepeatState(
  String answer, {
  required String submitCall,
  List<String> pileupCallsigns = const [],
}) {
  return initSingleCallRunStateMachine(
    initialState: HeRepeatCorrectCallAnswer(
      currentCallAnswer: answer,
      currentExchangeAnswer: '59 001',
      submitCall: submitCall,
      pileupCallsigns: pileupCallsigns,
    ),
    transitionListener: (_) {},
  );
}

StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
_machineInWaitingSubmitCall({
  List<String> pileupCallsigns = const [],
  AudioPlayType? audioPlayType,
}) {
  return initSingleCallRunStateMachine(
    initialState: WaitingSubmitCall(
      currentCallAnswer: 'B100IARU',
      currentExchangeAnswer: '59 001',
      pileupCallsigns: pileupCallsigns,
      audioPlayType: audioPlayType,
    ),
    transitionListener: (_) {},
  );
}

StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
_machineInReportMyExchange({String submitCall = 'B10'}) {
  return initSingleCallRunStateMachine(
    initialState: ReportMyExchange(
      currentCallAnswer: 'B100IARU',
      currentExchangeAnswer: '59 001',
      submitCall: submitCall,
      myExchange: '59 001',
      audioPlayType: NoPlay(),
      isOperateInput: true,
    ),
    transitionListener: (_) {},
  );
}

StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
_machineInHeAskForExchange({
  String submitCall = 'B100IARU',
  bool isPlayMyCall = false,
}) {
  return initSingleCallRunStateMachine(
    initialState: HeAskForExchange(
      currentCallAnswer: 'B100IARU',
      currentExchangeAnswer: '59 001',
      submitCall: submitCall,
      isPlayMyCall: isPlayMyCall,
    ),
    transitionListener: (_) {},
  );
}

StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
_machineInSubmitExchangeState({required String submitCall}) {
  return initSingleCallRunStateMachine(
    initialState: WaitingSubmitMyExchange(
      currentCallAnswer: 'B100IARU',
      currentExchangeAnswer: '59 001',
      submitCall: submitCall,
      audioPlayType: NoPlay(),
      isOperateInput: true,
    ),
    transitionListener: (_) {},
  );
}
