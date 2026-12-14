import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';
import 'package:ssb_runner/training/training_profile.dart';

const _input = InputSnapshot(call: '', exchange: '');

InputSnapshot _fields(String call, [String exchange = '']) =>
    InputSnapshot(call: call, exchange: exchange);

void main() {
  group('WaitingCallCopy', () {
    test(
      'Enter without a callsign replays the question and keeps the phase',
      () {
        final recorder = _Recorder();
        final machine = _runMachine(recorder: recorder);

        final toState = machine.transition(
          CmdEnter(input: _input, myExchange: '1'),
        );

        expect(toState, isA<WaitingCallCopy>());
        final effects = recorder.lastEffects;
        expect(effects.single, isA<PlayRemoteAudio>());
        expect((effects.single as PlayRemoteAudio).playType, isA<PlayPileup>());
      },
    );

    test(
      'Enter with an exact callsign starts the report with the callsign',
      () {
        final recorder = _Recorder();
        final machine = _runMachine(recorder: recorder);

        final toState = machine.transition(
          CmdEnter(input: _fields('AB4LD'), myExchange: '002'),
        );

        expect(toState, isA<SendingMyReport>());
        final report = toState! as SendingMyReport;
        expect(report.submitCall, 'AB4LD');
        expect(report.includeCall, isTrue);
        expect(report.returnState, isA<WaitingCallCopy>());
        final play = recorder.lastEffects.whereType<PlayMyAudio>().single;
        expect(play.spec, isA<MyCallAndExchange>());
        expect((play.spec as MyCallAndExchange).call, 'AB4LD');
        expect((play.spec as MyCallAndExchange).myExchange, '002');
        expect(play.onComplete, isA<EvtTxCompleted>());
      },
    );

    test('Enter with a partial suffix switches to the matching caller', () {
      final machine = _runMachine();

      final toState =
          machine.transition(CmdEnter(input: _fields('ZB'), myExchange: '002'))!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.currentExchangeAnswer, '519');
      expect(toState.accentDir, 'UK');
    });

    test('ambiguous partial copy narrows the replay, timeout restores all', () {
      final machine = _runMachine(
        calls: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'WW7XX'],
        exchanges: const {
          'AB4LD': '208',
          'K7ZZ': '104',
          'W7ZZ': '305',
          'WW7XX': '882',
        },
        accents: const {
          'AB4LD': 'US',
          'K7ZZ': 'US',
          'W7ZZ': 'US',
          'WW7XX': 'US',
        },
      );

      final narrowed =
          machine.transition(CmdEnter(input: _fields('ZZ'), myExchange: '002'))!
              as WaitingCallCopy;
      expect(narrowed.narrowedCallsigns, ['K7ZZ', 'W7ZZ']);

      final restored = machine.transition(EvtIdleTimeout())! as WaitingCallCopy;
      expect(restored.narrowedCallsigns, isNull);
    });

    test('F2 is ignored with a hint and plays nothing', () {
      final recorder = _Recorder();
      _runMachine(recorder: recorder).transition(
        CmdSendMyExchange(input: _fields('AB4LD'), myExchange: '002'),
      );

      expect(recorder.lastEffects.single, isA<NotifyIgnoredShortcut>());
    });

    test(
      'F5 transmits the copied callsign and resolves the copy afterwards',
      () {
        final recorder = _Recorder();
        final machine = _runMachine(recorder: recorder);

        final stillWaiting = machine.transition(
          CmdSendHisCall(input: _fields('AB4LD')),
        );
        expect(stillWaiting, isA<WaitingCallCopy>());
        final play = recorder.lastEffects.whereType<PlayMyAudio>().single;
        expect((play.spec as MyHisCall).call, 'AB4LD');
        expect(play.onComplete, isA<EvtTxCompleted>());

        final toState = machine.transition(
          EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'AB4LD'),
        );
        expect(toState, isA<HeAskingMyExchange>());
        expect((toState! as HeAskingMyExchange).lastSentCall, 'AB4LD');
        expect(
          recorder.lastEffects.whereType<PlayRemoteAudio>().single.playType,
          isA<PlayNrRequest>(),
        );
      },
    );

    test('F5 partial copy pulls the matching caller into HeRepeatingCall', () {
      final machine = _runMachine()
        ..transition(CmdSendHisCall(input: _fields('ZB')));
      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'ZB'),
      );

      expect(toState, isA<HeRepeatingCall>());
      final repeat = toState! as HeRepeatingCall;
      expect(repeat.currentCallAnswer, '2M0NZB');
      expect(repeat.currentExchangeAnswer, '519');
      expect(repeat.lastSentCall, 'ZB');
    });
  });

  group('HeRepeatingCall', () {
    test('Enter locks the caller and reports with the copied callsign', () {
      final machine = _repeatMachine();

      final toState =
          machine.transition(
                CmdEnter(input: _fields('2M0NZB'), myExchange: '002'),
              )!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.submitCall, '2M0NZB');
      expect(toState.includeCall, isTrue);
    });

    test(
      'F2 (D4) reports from the current field, not the stale partial copy',
      () {
        final machine = _repeatMachine(submitCall: 'ZB');

        final toState =
            machine.transition(
                  CmdSendMyExchange(
                    input: _fields('2M0NZB'),
                    myExchange: '002',
                  ),
                )!
                as SendingMyReport;

        expect(toState.submitCall, '2M0NZB');
        expect(toState.includeCall, isTrue);
        expect(toState.currentCallAnswer, '2M0NZB');
      },
    );

    test('F2 without a callsign replays his callsign instead', () {
      final recorder = _Recorder();
      final machine = _repeatMachine(recorder: recorder);

      final toState = machine.transition(
        CmdSendMyExchange(input: _input, myExchange: '002'),
      );

      expect(toState, isA<HeRepeatingCall>());
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayCall>());
    });

    test('AGN replays his callsign behind our AGN', () {
      final recorder = _Recorder();
      _repeatMachine(recorder: recorder).transition(CmdAgain());

      expect(
        recorder.lastEffects.whereType<PlayMyAudio>().single.spec,
        isA<MyAgn>(),
      );
      expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
    });
  });

  group('HeAskingMyExchange', () {
    test('Enter with an unchanged callsign sends only the exchange', () {
      final machine = _askingMachine();

      final toState =
          machine.transition(
                CmdEnter(input: _fields('AB4LD'), myExchange: '002'),
              )!
              as SendingMyReport;

      expect(toState.submitCall, 'AB4LD');
      expect(toState.includeCall, isFalse);
    });

    test('Enter with a dirty callsign sends callsign + report', () {
      final machine = _askingMachine();

      final toState =
          machine.transition(
                CmdEnter(input: _fields('AB4LD/P'), myExchange: '002'),
              )!
              as SendingMyReport;

      expect(toState.submitCall, 'AB4LD/P');
      expect(toState.includeCall, isTrue);
    });

    test('semicolon sends the callsign when one is present', () {
      final machine = _askingMachine();

      final toState =
          machine.transition(
                CmdSendCallAndMyExchange(
                  input: _fields('AB4LD'),
                  myExchange: '002',
                ),
              )!
              as SendingMyReport;

      expect(toState.includeCall, isTrue);
    });

    test('AGN asks again with our callsign', () {
      final recorder = _Recorder();
      _askingMachine(recorder: recorder).transition(CmdAgain());

      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayNrRequest>());
      expect((play.playType as PlayNrRequest).includeMyCall, isTrue);
    });

    test('timeout repeats the request instead of stalling', () {
      final machine = _askingMachine();

      final toState = machine.transition(EvtIdleTimeout());

      expect(toState, isA<HeAskingMyExchange>());
    });
  });

  group('SendingMyReport', () {
    test('D1: a dirty callsign interrupts and restarts the report', () {
      final recorder = _Recorder();
      final machine = _reportingMachine(recorder: recorder);

      final toState = machine.transition(
        CmdEnter(input: _fields('B100806SSA'), myExchange: '002'),
      );

      expect(toState, isA<SendingMyReport>());
      final report = toState! as SendingMyReport;
      expect(report.submitCall, 'B100806SSA');
      expect(report.includeCall, isTrue);
      expect(
        report.returnState,
        isA<WaitingHisExchange>(),
        reason: 'the original return phase must survive the resend',
      );
      recorder.lastEffects.whereType<PlayMyAudio>().single;
    });

    test('an unchanged callsign never truncates the running report', () {
      final recorder = _Recorder();
      _reportingMachine(recorder: recorder)
          .transition(CmdEnter(input: _fields('SB100SSA'), myExchange: '002'));

      expect(recorder.lastEffects, isEmpty);
    });

    test('Esc cancels the transmission and returns to the saved phase', () {
      final recorder = _Recorder();
      final machine = _reportingMachine(recorder: recorder);

      final toState = machine.transition(CmdCancel());

      expect(toState, isA<WaitingHisExchange>());
      expect(recorder.lastEffects.whereType<StopAudio>(), hasLength(1));
      expect(
        recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
        RetryTimerPolicy.arm,
      );
      expect(
        recorder.lastEffects.whereType<MoveFocus>(),
        isEmpty,
        reason: 'cancelling a report must not move the caret',
      );
    });

    test('completion moves to WaitingHisExchange, focuses the serial, and '
        'recomputes the reply from the new baseline', () {
      final recorder = _Recorder();
      final machine = _reportingMachine(
        recorder: recorder,
        includeCall: true,
        submitCall: 'SB100806SSA',
      );

      final toState =
          machine.transition(
                EvtTxCompleted(kind: TxKind.report, sentCall: 'SB100806SSA'),
              )!
              as WaitingHisExchange;

      expect(toState.lastSentCall, 'SB100806SSA');
      final effects = recorder.lastEffects;
      expect(
        effects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );
      final reply = effects.whereType<PlayRemoteAudio>().single;
      expect(reply.playType, isA<PlayCallExchange>());
      expect((reply.playType as PlayCallExchange).call, 'SB100SSA');
      expect((reply.playType as PlayCallExchange).exchangeToPlay, '806');
    });

    test('F1 and F8 abandon the round without blocking the report forever', () {
      for (final command in <QsoCommand>[CmdCq(), CmdNoCopy()]) {
        final recorder = _Recorder();
        _reportingMachine(recorder: recorder).transition(command);

        expect(
          recorder.lastEffects.whereType<AbandonAndFetchNext>(),
          hasLength(1),
        );
        expect(recorder.lastEffects.whereType<PlayMyAudio>(), hasLength(1));
      }
    });
  });

  group('WaitingHisExchange', () {
    test('P0: a dirty callsign with an empty serial resends the report', () {
      final recorder = _Recorder();
      final machine = _waitingHisExchangeMachine(recorder: recorder);

      final toState =
          machine.transition(
                CmdEnter(input: _fields('SB100806SSA'), myExchange: '002'),
              )!
              as SendingMyReport;

      expect(toState.submitCall, 'SB100806SSA');
      expect(toState.includeCall, isTrue);
      expect(toState.returnState, isA<WaitingHisExchange>());
      final play = recorder.lastEffects.whereType<PlayMyAudio>().single;
      expect((play.spec as MyCallAndExchange).call, 'SB100806SSA');
    });

    test(
      'D2: an unchanged callsign with an empty serial re-listens silently',
      () {
        final recorder = _Recorder();
        final machine = _waitingHisExchangeMachine(recorder: recorder);

        final toState = machine.transition(
          CmdEnter(input: _fields('SB100SSA'), myExchange: '002'),
        );

        expect(toState, isA<WaitingHisExchange>());
        expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
        expect(
          recorder.lastEffects.whereType<PlayRemoteAudio>().single.playType,
          isA<PlayExchange>(),
        );
      },
    );

    test('both fields present signs off, announcing a dirty callsign once', () {
      final recorder = _Recorder();
      final machine = _waitingHisExchangeMachine(recorder: recorder);

      final toState =
          machine.transition(
                CmdEnter(
                  input: _fields('SB100806SSA', '806'),
                  myExchange: '002',
                ),
              )!
              as SigningOff;

      expect(toState.correctedCall, 'SB100806SSA');
      expect(toState.submitCall, 'SB100SSA');
      expect(toState.submitExchange, '806');
      final commit = recorder.lastEffects.whereType<CommitQso>().single;
      expect(commit.correctExchange, '806');
      final advance = recorder.lastEffects
          .whereType<AdvanceAfterSignOff>()
          .single;
      expect(advance.workedCallsign, 'SB100SSA');
    });

    test('an unchanged callsign signs off without repeating the callsign', () {
      final machine = _waitingHisExchangeMachine();

      final toState =
          machine.transition(
                CmdEnter(input: _fields('SB100SSA', '806'), myExchange: '002'),
              )!
              as SigningOff;

      expect(toState.correctedCall, isNull);
    });

    test('P3: an empty callsign with a serial is blocked', () {
      final recorder = _Recorder();
      final machine = _waitingHisExchangeMachine(recorder: recorder);

      final toState = machine.transition(
        CmdEnter(input: _fields('', '806'), myExchange: '002'),
      );

      expect(toState, isA<WaitingHisExchange>());
      expect(
        recorder.lastEffects.whereType<NotifyIgnoredShortcut>(),
        hasLength(1),
      );
      expect(recorder.lastEffects.whereType<CommitQso>(), isEmpty);
    });

    test(
      'P1: semicolon with a dirty callsign re-sends instead of retrying',
      () {
        final machine = _waitingHisExchangeMachine();

        final toState =
            machine.transition(
                  CmdSendCallAndMyExchange(
                    input: _fields('JE1YEM'),
                    myExchange: '061',
                  ),
                )!
                as SendingMyReport;

        expect(toState.submitCall, 'JE1YEM');
        expect(toState.includeCall, isTrue);
      },
    );

    test('P2: F5 rebases the callsign and recomputes his reply', () {
      final recorder = _Recorder();
      final machine = _waitingHisExchangeMachine(recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('SB100806SSA')));
      final toState =
          machine.transition(
                EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'SB100806SSA'),
              )!
              as WaitingHisExchange;

      expect(toState.lastSentCall, 'SB100806SSA');
      final reply = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(reply.playType, isA<PlayCallExchange>());
    });

    test('F2 sends our serial and then lets him repeat', () {
      final recorder = _Recorder();
      final machine = _waitingHisExchangeMachine(recorder: recorder);

      final toState = machine.transition(
        CmdSendMyExchange(input: _fields('SB100SSA'), myExchange: '002'),
      );
      expect(toState, isA<WaitingHisExchange>());
      final play = recorder.lastEffects.whereType<PlayMyAudio>().single;
      expect(play.spec, isA<MyExchangeOnly>());

      machine.transition(EvtTxCompleted(kind: TxKind.exchangeOnly));
      expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
    });

    test('D3: F3 signs off only when both fields are filled', () {
      final recorder = _Recorder();
      final machine = _waitingHisExchangeMachine(recorder: recorder);

      final withBoth = machine.transition(
        CmdSendTu(input: _fields('SB100SSA', '806'), myExchange: '002'),
      );
      expect(withBoth, isA<SigningOff>());

      final empty = _waitingHisExchangeMachine(recorder: _Recorder())
          .transition(CmdSendTu(input: _input, myExchange: '002'));
      expect(empty, isA<WaitingHisExchange>());
    });
  });

  group('SigningOff', () {
    test('ignores every shortcut except Esc and a new question', () {
      final machine = _runMachine(initial: _signingOff());
      final before = machine.currentState;

      for (final command in <QsoCommand>[
        CmdEnter(input: _fields('SB100SSA', '806'), myExchange: '002'),
        CmdSendCallAndMyExchange(input: _fields('SB100SSA'), myExchange: '002'),
        CmdSendHisCall(input: _fields('SB100SSA')),
        CmdSendMyExchange(input: _fields('SB100SSA'), myExchange: '002'),
        CmdAgain(),
        CmdCq(),
        CmdNoCopy(),
        CmdSendTu(input: _fields('SB100SSA', '806'), myExchange: '002'),
        CmdSendMyCall(input: _fields('SB100SSA')),
        CmdWorkedBefore(),
      ]) {
        expect(machine.transition(command), same(before));
      }

      machine.transition(CmdCancel());
      expect(machine.currentState, same(before));
    });

    test('a replacement question rolls back into WaitingCallCopy', () {
      final recorder = _Recorder();
      final machine = _runMachine(initial: _signingOff(), recorder: recorder);

      final toState = machine.transition(_roundReplaced());

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).currentCallAnswer, 'C3CCC');
      expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
    });
  });

  group('签字副作用顺序', () {
    test('Run 签字：播音后立即清框、落库、推进', () {
      final recorder = _Recorder();
      _waitingHisExchangeMachine(recorder: recorder).transition(
        CmdEnter(input: _fields('SB100SSA', '806'), myExchange: '002'),
      );

      final effects = recorder.lastEffects;
      expect(effects[0], isA<UpdateRetryTimer>());
      expect(effects[1], isA<PlayMyAudio>());
      expect(effects[2], isA<ClearInput>());
      expect(effects[3], isA<CommitQso>());
      expect(effects[4], isA<AdvanceAfterSignOff>());
    });
  });

  group('焦点归属矩阵 (D6–D8)', () {
    test('Run 分号发报与完成都不产生 MoveFocus', () {
      final recorder = _Recorder();
      final machine = _waitingCallCopyMachine(recorder: recorder);

      final report =
          machine.transition(
                CmdSendCallAndMyExchange(
                  input: _fields('AB4LD'),
                  myExchange: '002',
                ),
              )!
              as SendingMyReport;
      expect(report.focusOnComplete, isNull);

      machine.transition(
        EvtTxCompleted(kind: TxKind.report, sentCall: 'AB4LD'),
      );
      expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
    });

    test('Run F2 发报与完成都不产生 MoveFocus', () {
      final recorder = _Recorder();
      final machine = _askingMachine(recorder: recorder);

      final report =
          machine.transition(
                CmdSendMyExchange(input: _fields('AB4LD'), myExchange: '002'),
              )!
              as SendingMyReport;
      expect(report.focusOnComplete, isNull);

      machine.transition(
        EvtTxCompleted(kind: TxKind.report, sentCall: 'AB4LD'),
      );
      expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
    });

    test('Run Enter 发报播完后跳到序号框', () {
      final recorder = _Recorder();
      final machine = _waitingCallCopyMachine(recorder: recorder);

      final report =
          machine.transition(
                CmdEnter(input: _fields('AB4LD'), myExchange: '002'),
              )!
              as SendingMyReport;
      expect(report.focusOnComplete, QsoFocusTarget.exchange);

      machine.transition(
        EvtTxCompleted(kind: TxKind.report, sentCall: 'AB4LD'),
      );
      expect(
        recorder.lastEffects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );
    });

    test('Run 分号重发覆盖了 Enter：播完不跳焦 (D1)', () {
      final recorder = _Recorder();
      final machine = _reportingMachine(recorder: recorder);

      final resent =
          machine.transition(
                CmdSendCallAndMyExchange(
                  input: _fields('B100806SSA'),
                  myExchange: '002',
                ),
              )!
              as SendingMyReport;
      expect(resent.focusOnComplete, isNull);

      machine.transition(
        EvtTxCompleted(kind: TxKind.report, sentCall: 'B100806SSA'),
      );
      expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
    });

    test('Run Enter 重发覆盖了分号：播完跳焦 (D1)', () {
      final recorder = _Recorder();
      final machine = _runMachine(
        initial: SendingMyReport(
          currentCallAnswer: 'SB100SSA',
          currentExchangeAnswer: '806',
          submitCall: 'SB100806SSA',
          myExchange: '002',
          includeCall: true,
          returnState: _waitingHisExchangeMachine().currentState,
          accentDir: 'US',
        ),
        recorder: recorder,
      );

      final resent =
          machine.transition(
                CmdEnter(input: _fields('SB100807SSA'), myExchange: '002'),
              )!
              as SendingMyReport;
      expect(resent.focusOnComplete, QsoFocusTarget.exchange);

      machine.transition(
        EvtTxCompleted(kind: TxKind.report, sentCall: 'SB100807SSA'),
      );
      expect(
        recorder.lastEffects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );
    });

    test('Run 所有手动发射键在全阶段都不产生 MoveFocus', () {
      final states = <SingleCallRunState>[
        _waitingCallCopy(),
        _repeatMachine().currentState,
        _askingMachine().currentState,
        _waitingHisExchangeMachine().currentState,
      ];
      final commands = <QsoCommand>[
        CmdSendCallAndMyExchange(input: _fields('AB4LD'), myExchange: '1'),
        CmdSendMyExchange(input: _fields('AB4LD'), myExchange: '1'),
        CmdSendHisCall(input: _fields('AB4LD')),
        CmdAgain(),
        CmdCq(),
        CmdNoCopy(),
        CmdSendMyCall(input: _fields('AB4LD')),
        CmdWorkedBefore(),
      ];

      for (final state in states) {
        for (final command in commands) {
          final recorder = _Recorder();
          _runMachine(initial: state, recorder: recorder).transition(command);
          expect(
            recorder.lastEffects.whereType<MoveFocus>(),
            isEmpty,
            reason:
                '${state.runtimeType} with ${command.runtimeType} must not move '
                'the caret (D6)',
          );
        }
      }
    });

    test('S&P 分号 pounce 不产生 MoveFocus，Enter 产生', () {
      final semicolon = _Recorder();
      _runMachine(
        initial: _spListening(),
        sp: true,
        recorder: semicolon,
      ).transition(
        CmdSendCallAndMyExchange(input: _fields('A1AAA'), myExchange: '1'),
      );
      expect(semicolon.lastEffects.whereType<MoveFocus>(), isEmpty);

      final enter = _Recorder();
      _runMachine(
        initial: _spListening(),
        sp: true,
        recorder: enter,
      ).transition(CmdEnter(input: _fields('A1AAA'), myExchange: '1'));
      expect(
        enter.lastEffects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );
    });

    test('S&P F4 pounce 不产生 MoveFocus', () {
      final recorder = _Recorder();
      _runMachine(
        initial: _spListening(),
        sp: true,
        recorder: recorder,
      ).transition(CmdSendMyCall(input: _fields('A1AAA')));
      expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
    });
  });

  group('D3 悬空键收口', () {
    test('F3 / F4 / F6 never interrupt a report or a sign-off', () {
      final states = <SingleCallRunState>[
        _reportingMachine().currentState,
        _signingOff(),
        _spSigningOff(),
      ];
      final commands = <QsoCommand>[
        CmdSendTu(input: _fields('AB4LD', '208'), myExchange: '1'),
        CmdSendMyCall(input: _fields('AB4LD')),
        CmdWorkedBefore(),
      ];

      for (final state in states) {
        for (final command in commands) {
          final recorder = _Recorder();
          final machine = _runMachine(
            initial: state,
            sp: state is SpSigningOff,
            recorder: recorder,
          );
          final before = machine.currentState;
          expect(machine.transition(command), same(before));
          expect(
            recorder.lastEffects,
            isEmpty,
            reason: '${state.runtimeType} must not play ${command.runtimeType}',
          );
        }
      }
    });

    test('S&P keeps F3 / F6 audible outside the sign-off phase', () {
      for (final state in <SingleCallRunState>[_spListening(), _spWaiting()]) {
        final recorder = _Recorder();
        final machine = _runMachine(
          initial: state,
          sp: true,
          recorder: recorder,
        )..transition(CmdSendTu(input: _input, myExchange: '1'));
        expect(
          recorder.lastEffects.whereType<PlayMyAudio>().single.spec,
          isA<MyTu>(),
        );

        machine.transition(CmdWorkedBefore());
        expect(
          recorder.lastEffects.whereType<PlayMyAudio>().single.spec,
          isA<MyBefore>(),
        );
      }
    });
  });

  group('abandon commands', () {
    test('all active Run phases emit CQ / NO COPY plus a round fetch', () {
      final states = <SingleCallRunState>[
        _waitingCallCopy(),
        _repeatMachine().currentState,
        _askingMachine().currentState,
        _waitingHisExchangeMachine().currentState,
        _reportingMachine().currentState,
      ];

      for (final state in states) {
        for (final command in <QsoCommand>[CmdCq(), CmdNoCopy()]) {
          final recorder = _Recorder();
          _runMachine(initial: state, recorder: recorder).transition(command);
          expect(
            recorder.lastEffects.whereType<AbandonAndFetchNext>(),
            hasLength(1),
            reason: '${state.runtimeType} with $command',
          );
        }
      }
    });
  });

  group('exhaustiveness', () {
    test('every command is handled in every Run phase', () {
      for (final state in <SingleCallRunState>[
        _waitingCallCopy(),
        _repeatMachine().currentState,
        _askingMachine().currentState,
        _waitingHisExchangeMachine().currentState,
        _reportingMachine().currentState,
        _signingOff(),
      ]) {
        for (final command in _allCommands()) {
          final recorder = _Recorder();
          final machine = _runMachine(initial: state, recorder: recorder);
          expect(
            machine.transition(command),
            isNotNull,
            reason: '${state.runtimeType} dropped ${command.runtimeType}',
          );
          expect(recorder.dropped, isEmpty);
        }
      }
    });

    test('every command is handled in every S&P phase', () {
      for (final state in <SingleCallRunState>[
        _spListening(),
        _spWaiting(),
        _spSigningOff(),
      ]) {
        for (final command in _allCommands()) {
          final recorder = _Recorder();
          final machine = _runMachine(
            initial: state,
            sp: true,
            recorder: recorder,
          );
          expect(
            machine.transition(command),
            isNotNull,
            reason: '${state.runtimeType} dropped ${command.runtimeType}',
          );
          expect(recorder.dropped, isEmpty);
        }
      }
    });

    test('Search & Pounce never double-plays its own audio', () {
      final recorder = _Recorder();
      _runMachine(
        initial: _spListening(),
        sp: true,
        recorder: recorder,
      ).transition(CmdEnter(input: _fields('A1AAA'), myExchange: '1'));

      expect(recorder.lastEffects.whereType<PlayMyAudio>(), hasLength(1));
      expect(
        recorder.lastEffects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );
    });
  });
}

// region fixtures

const _pileup = ['AB4LD', '2M0NZB', 'K7ZZ', 'WW7XX'];
const _exchanges = {
  'AB4LD': '208',
  '2M0NZB': '519',
  'K7ZZ': '104',
  'WW7XX': '882',
};
const _accents = {'AB4LD': 'US', '2M0NZB': 'UK', 'K7ZZ': 'US', 'WW7XX': 'US'};

WaitingCallCopy _waitingCallCopy() {
  return WaitingCallCopy(
    currentCallAnswer: 'AB4LD',
    currentExchangeAnswer: '208',
    pileupCallsigns: _pileup,
    pileupExchanges: _exchanges,
    pileupAccents: _accents,
  );
}

QsoStateMachine _runMachine({
  SingleCallRunState? initial,
  _Recorder? recorder,
  bool sp = false,
  List<String> calls = _pileup,
  Map<String, String> exchanges = _exchanges,
  Map<String, String> accents = _accents,
}) {
  void listener(Transition<SingleCallRunState, QsoCommand, List<QsoEffect>> t) {
    if (t is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      recorder?.add(t.event, t.to, t.sideEffect ?? const []);
    } else {
      recorder?.dropped.add(t.event);
    }
  }

  if (sp) {
    final wanted = initial;
    final base = wanted is SpListeningCq
        ? wanted
        : SpListeningCq(
            currentCallAnswer: 'A1AAA',
            currentExchangeAnswer: '007',
          );
    final machine = initSearchAndPounceRunStateMachine(
      initialState: base,
      transitionListener: listener,
    );
    if (wanted is SpWaitingHisExchange) {
      machine.transition(CmdEnter(input: _fields('A1AAA'), myExchange: '1'));
    } else if (wanted is SpSigningOff) {
      machine
        ..transition(CmdEnter(input: _fields('A1AAA'), myExchange: '1'))
        ..transition(CmdEnter(input: _fields('A1AAA', '007'), myExchange: '1'));
    }
    return machine;
  }
  return initSingleCallRunStateMachine(
    initialState:
        initial ??
        WaitingCallCopy(
          currentCallAnswer: calls.first,
          currentExchangeAnswer: exchanges[calls.first] ?? '208',
          pileupCallsigns: calls,
          pileupExchanges: exchanges,
          pileupAccents: accents,
        ),
    transitionListener: listener,
  );
}

QsoStateMachine _repeatMachine({
  String submitCall = 'AB4LD',
  _Recorder? recorder,
}) {
  return _runMachine(
    initial: HeRepeatingCall(
      currentCallAnswer: '2M0NZB',
      currentExchangeAnswer: '519',
      lastSentCall: submitCall,
      pileupCallsigns: _pileup,
      pileupExchanges: _exchanges,
      pileupAccents: _accents,
      accentDir: 'UK',
    ),
    recorder: recorder,
  );
}

QsoStateMachine _askingMachine({
  _Recorder? recorder,
  bool isPlayMyCall = false,
}) {
  return _runMachine(
    initial: HeAskingMyExchange(
      currentCallAnswer: 'AB4LD',
      currentExchangeAnswer: '208',
      lastSentCall: 'AB4LD',
      isPlayMyCall: isPlayMyCall,
      accentDir: 'US',
    ),
    recorder: recorder,
  );
}

QsoStateMachine _reportingMachine({
  _Recorder? recorder,
  bool includeCall = false,
  String submitCall = 'SB100SSA',
}) {
  return _runMachine(
    initial: SendingMyReport(
      currentCallAnswer: 'SB100SSA',
      currentExchangeAnswer: '806',
      submitCall: submitCall,
      myExchange: '002',
      includeCall: includeCall,
      returnState: _waitingHisExchangeMachine().currentState,
      accentDir: 'US',
      // These fixtures model a report started with ESM (`Enter`).
      focusOnComplete: QsoFocusTarget.exchange,
    ),
    recorder: recorder,
  );
}

QsoStateMachine _waitingCallCopyMachine({_Recorder? recorder}) {
  return _runMachine(initial: _waitingCallCopy(), recorder: recorder);
}

QsoStateMachine _waitingHisExchangeMachine({_Recorder? recorder}) {
  return _runMachine(
    initial: WaitingHisExchange(
      currentCallAnswer: 'SB100SSA',
      currentExchangeAnswer: '806',
      lastSentCall: 'SB100SSA',
      accentDir: 'US',
    ),
    recorder: recorder,
  );
}

SigningOff _signingOff() {
  return SigningOff(
    currentCallAnswer: 'SB100SSA',
    currentExchangeAnswer: '806',
    submitCall: 'SB100SSA',
    submitExchange: '806',
  );
}

SpListeningCq _spListening() =>
    SpListeningCq(currentCallAnswer: 'A1AAA', currentExchangeAnswer: '007');

SpWaitingHisExchange _spWaiting() => SpWaitingHisExchange(
  currentCallAnswer: 'A1AAA',
  currentExchangeAnswer: '007',
);

SpSigningOff _spSigningOff() => SpSigningOff(
  currentCallAnswer: 'A1AAA',
  currentExchangeAnswer: '007',
  submitCall: 'A1AAA',
  submitExchange: '007',
  myExchange: '1',
);

EvtRoundReplaced _roundReplaced() => EvtRoundReplaced(
  nextAnswer: ContestAnswer(
    callSign: 'C3CCC',
    exchange: '59 002',
    pileupCallsigns: const ['C3CCC'],
    mode: TrainingMode.pileup,
  ),
  pileupAccents: const {'C3CCC': 'US'},
  reason: RoundReplaceReason.nextCall,
);

List<QsoCommand> _allCommands() => [
  CmdEnter(input: _fields('AB4LD'), myExchange: '1'),
  CmdSendCallAndMyExchange(input: _fields('AB4LD'), myExchange: '1'),
  CmdSendHisCall(input: _fields('AB4LD')),
  CmdSendMyExchange(input: _fields('AB4LD'), myExchange: '1'),
  CmdAgain(),
  CmdCq(),
  CmdNoCopy(),
  CmdCancel(),
  CmdWipe(),
  CmdSendTu(input: _fields('AB4LD', '208'), myExchange: '1'),
  CmdSendMyCall(input: _fields('AB4LD')),
  CmdWorkedBefore(),
  EvtTxCompleted(kind: TxKind.report, sentCall: 'AB4LD'),
  EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'AB4LD'),
  EvtTxCompleted(kind: TxKind.exchangeOnly),
  EvtTxCompleted(kind: TxKind.signingOff),
  EvtIdleTimeout(),
];

class _Recorder {
  final List<
    ({QsoCommand event, SingleCallRunState to, List<QsoEffect> effects})
  >
  transitions = [];
  final List<QsoCommand> dropped = [];

  void add(QsoCommand event, SingleCallRunState to, List<QsoEffect> effects) {
    transitions.add((event: event, to: to, effects: effects));
  }

  List<QsoEffect> get lastEffects => transitions.last.effects;
}

// endregion
