import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state_machine.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/training_profile.dart';

const _input = InputSnapshot(call: '', exchange: '');

InputSnapshot _fields(String call, [String exchange = '']) =>
    InputSnapshot(call: call, exchange: exchange);

const _pileup = ['AB4LD', '2M0NZB', 'K7ZZ', 'W7ZZ'];
const _exchanges = {
  'AB4LD': '208',
  '2M0NZB': '519',
  'K7ZZ': '104',
  'W7ZZ': '305',
};
const _accents = {'AB4LD': 'US', '2M0NZB': 'UK', 'K7ZZ': 'US', 'W7ZZ': 'US'};

void main() {
  group('WaitingCallCopy', () {
    test('a replacement question replays the new pile-up', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _waitingCallCopy(), recorder: recorder);

      final toState = machine.transition(
        _roundReplaced(calls: const ['C3CCC', 'D4DDD']),
      );

      expect(toState, isA<WaitingCallCopy>());
      final next = toState! as WaitingCallCopy;
      expect(next.currentCallAnswer, 'C3CCC');
      expect(next.currentExchangeAnswer, '59 004');
      expect(next.pileupCallsigns, ['C3CCC', 'D4DDD']);
      expect(next.pileupAccents, {'C3CCC': 'US', 'D4DDD': 'UK'});
      expect(recorder.lastEffects[0], isA<PlayRemoteAudio>());
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayPileup>());
      expect(play.resetStream, isTrue);
      expect(
        recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
        RetryTimerPolicy.arm,
      );
    });

    test('a replacement question never inherits the old target accent', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: ['AB4LD'],
            exchanges: {'AB4LD': '208'},
            accents: {'AB4LD': 'UK'},
          ),
        ),
        recorder: recorder,
      );

      final toState =
          machine.transition(
                EvtRoundReplaced(
                  nextAnswer: ContestAnswer(
                    callSign: 'K1ABC',
                    exchange: '59 002',
                    pileup: const PileupRound(
                      callsigns: ['K1ABC'],
                      exchanges: {'K1ABC': '59 002'},
                    ),
                    mode: TrainingMode.pileup,
                  ),
                  pileupAccents: const {'K1ABC': 'US'},
                  reason: RoundReplaceReason.nextCall,
                ),
              )!
              as WaitingCallCopy;

      expect(toState.currentCallAnswer, 'K1ABC');
      expect(toState.pileupAccents, {'K1ABC': 'US'});
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.accentDir, 'US');
      expect(play.pileupAccents, {'K1ABC': 'US'});
    });

    test('the first question replays the caller with its locked accent', () {
      final effects = initialEffectsFor(
        WaitingCallCopy(
          copied: const QsoPair(call: 'K1ABC', exchange: '59 002'),
          pileup: const PileupRound(
            callsigns: ['K1ABC'],
            exchanges: {'K1ABC': '59 002'},
            accents: {'K1ABC': 'US'},
          ),
        ),
      );

      final play = effects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayCall>());
      expect(play.accentDir, 'US');
    });

    test('F5 without a callsign is reported as an ignored shortcut', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _waitingCallCopy(), recorder: recorder);

      final toState = machine.transition(CmdSendHisCall(input: _input));

      expect(toState, isA<WaitingCallCopy>());
      final ignored = recorder.lastEffects
          .whereType<NotifyIgnoredShortcut>()
          .single;
      expect(ignored.operation, OperationEvent.hisCall);
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
    });

    test('a completion without a callsign changes nothing', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _waitingCallCopy(), recorder: recorder);
      final before = machine.currentState;

      final toState = machine.transition(EvtTxCompleted(kind: TxKind.hisCall));

      expect(toState, same(before));
      expect(recorder.lastEffects, isEmpty);
    });
  });

  group('HeRepeatingCall', () {
    test('a replacement question rolls back into WaitingCallCopy', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);

      final toState = machine.transition(
        _roundReplaced(calls: const ['C3CCC']),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).currentCallAnswer, 'C3CCC');
      expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
    });

    test('F5 without a callsign is reported as an ignored shortcut', () {
      final recorder = _Recorder();
      _machine(
        initial: _repeating(),
        recorder: recorder,
      ).transition(CmdSendHisCall(input: _input));

      expect(
        recorder.lastEffects
            .whereType<NotifyIgnoredShortcut>()
            .single
            .operation,
        OperationEvent.hisCall,
      );
    });

    test('an empty completion leaves the phase untouched', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);
      final before = machine.currentState;

      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: ''),
      );

      expect(toState, same(before));
      expect(recorder.lastEffects, isEmpty);
    });

    test('Enter without a callsign makes him repeat his callsign', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);

      final toState = machine.transition(
        CmdEnter(input: _input, myExchange: '061'),
      );

      expect(toState, isA<HeRepeatingCall>());
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayCall>());
      expect((play.playType as PlayCall).callToPlay, '2M0NZB');
      expect(play.resetStream, isTrue);
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
    });

    test('an ambiguous submit narrows the round into WaitingCallCopy', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);

      final toState = machine.transition(
        CmdEnter(input: _fields('ZZ'), myExchange: '061'),
      );

      expect(toState, isA<WaitingCallCopy>());
      final narrowed = toState! as WaitingCallCopy;
      expect(narrowed.narrowedCallsigns, ['K7ZZ', 'W7ZZ']);
      expect(
        narrowed.currentCallAnswer,
        'AB4LD',
        reason: 'the narrowed replay keeps the pile-up primary on the wire',
      );
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect((play.playType as PlayPileup).calls, ['K7ZZ', 'W7ZZ']);
      expect(
        recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
        RetryTimerPolicy.arm,
      );
    });

    test('a submit that matches nobody reports to the current caller and keeps '
        'his voice', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: HeRepeatingCall(
          copied: const QsoPair(call: '2M0NZB', exchange: '519'),
          lastSentCall: '2M0NZB',
          accentDir: 'UK',
        ),
        recorder: recorder,
      );

      final toState =
          machine.transition(
                CmdEnter(input: _fields('W9QQ'), myExchange: '061'),
              )!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.submitCall, 'W9QQ');
      expect(toState.accentDir, 'UK');
      expect(toState.includeCall, isTrue);
    });

    test(
      'F5 with a copy that matches nobody falls back to the pile-up primary',
      () {
        final recorder = _Recorder();
        final machine = _machine(initial: _repeating(), recorder: recorder)
          ..transition(CmdSendHisCall(input: _fields('W9QQ')));

        final toState = machine.transition(
          EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'W9QQ'),
        );

        expect(toState, isA<WaitingCallCopy>());
        final waiting = toState! as WaitingCallCopy;
        expect(waiting.currentCallAnswer, 'AB4LD');
        expect(waiting.currentExchangeAnswer, '208');
        expect(waiting.narrowedCallsigns, isNull);
        expect(
          recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
          RetryTimerPolicy.arm,
        );
      },
    );

    test('repeating the exact callsign asks for our report', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('2M0NZB')));

      final toState =
          machine.transition(
                EvtTxCompleted(kind: TxKind.hisCall, sentCall: '2M0NZB'),
              )!
              as HeAskingMyExchange;

      expect(toState.lastSentCall, '2M0NZB');
      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.accentDir, 'UK');
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayNrRequest>());
      expect((play.playType as PlayNrRequest).includeMyCall, isFalse);
    });
  });

  group('HeAskingMyExchange', () {
    test('a replacement question rolls back into WaitingCallCopy', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _asking(), recorder: recorder);

      final toState = machine.transition(
        _roundReplaced(calls: const ['C3CCC']),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).currentCallAnswer, 'C3CCC');
    });

    test('a semicolon without a callsign reuses the agreed callsign', () {
      final machine = _machine(initial: _asking());

      final toState =
          machine.transition(
                CmdSendCallAndMyExchange(input: _input, myExchange: '061'),
              )!
              as SendingMyReport;

      expect(toState.submitCall, 'AB4LD');
      expect(toState.includeCall, isFalse);
    });

    test('F5 without a callsign is reported as an ignored shortcut', () {
      final recorder = _Recorder();
      _machine(
        initial: _asking(),
        recorder: recorder,
      ).transition(CmdSendHisCall(input: _input));

      expect(
        recorder.lastEffects
            .whereType<NotifyIgnoredShortcut>()
            .single
            .operation,
        OperationEvent.hisCall,
      );
    });

    test('an empty completion leaves the phase untouched', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _asking(), recorder: recorder);
      final before = machine.currentState;

      expect(
        machine.transition(EvtTxCompleted(kind: TxKind.hisCall)),
        same(before),
      );
      expect(recorder.lastEffects, isEmpty);
    });

    test('a different callsign falls back to repeating the new copy', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _asking(), recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('AB4')));

      final toState =
          machine.transition(
                EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'AB4'),
              )!
              as HeRepeatingCall;

      expect(toState.currentCallAnswer, 'AB4LD');
      expect(toState.lastSentCall, 'AB4');
      expect(toState.pileupCallsigns, isEmpty);
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect((play.playType as PlayCall).callToPlay, 'AB4LD');
      expect(play.resetStream, isTrue);
    });
  });

  group('SendingMyReport', () {
    test(
      'a replacement question rolls into the next round even mid-report',
      () {
        final recorder = _Recorder();
        final machine = _machine(initial: _reporting(), recorder: recorder);

        final toState = machine.transition(
          _roundReplaced(calls: const ['C3CCC', 'D4DDD']),
        );

        expect(toState, isA<WaitingCallCopy>());
        expect((toState! as WaitingCallCopy).currentCallAnswer, 'C3CCC');
        expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
      },
    );
  });

  group('WaitingHisExchange', () {
    test('a replacement question rolls back into WaitingCallCopy', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: _waitingHisExchange(),
        recorder: recorder,
      );

      final toState = machine.transition(
        _roundReplaced(calls: const ['C3CCC']),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).currentCallAnswer, 'C3CCC');
    });

    test('a semicolon without a callsign only repeats his exchange', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: _waitingHisExchange(),
        recorder: recorder,
      );

      final toState = machine.transition(
        CmdSendCallAndMyExchange(input: _input, myExchange: '061'),
      );

      expect(toState, isA<WaitingHisExchange>());
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.resetStream, isTrue);
      expect(play.playType, isA<PlayExchange>());
    });

    test('F5 without a callsign is reported as an ignored shortcut', () {
      final recorder = _Recorder();
      _machine(
        initial: _waitingHisExchange(),
        recorder: recorder,
      ).transition(CmdSendHisCall(input: _input));

      expect(
        recorder.lastEffects
            .whereType<NotifyIgnoredShortcut>()
            .single
            .operation,
        OperationEvent.hisCall,
      );
    });

    test('an empty F5 completion keeps the last sent callsign', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: _waitingHisExchange(),
        recorder: recorder,
      );
      final before = machine.currentState;

      expect(
        machine.transition(EvtTxCompleted(kind: TxKind.hisCall)),
        same(before),
      );
      expect(recorder.lastEffects, isEmpty);
    });
  });

  group('pile-up matching', () {
    test('a submission that matches nobody never reports to the primary '
        'caller and queues a readback then replay', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _waitingCallCopy(), recorder: recorder);

      final toState = machine.transition(
        CmdEnter(input: _fields('W9QQ'), myExchange: '061'),
      );

      expect(toState, isA<WaitingCallCopy>());
      final waiting = toState! as WaitingCallCopy;
      expect(waiting.narrowedCallsigns, isNull);
      expect(waiting.currentCallAnswer, 'AB4LD');
      expect(waiting.currentExchangeAnswer, '208');
      expect(waiting.pileupCallsigns, _pileup);
      expect(waiting.pileup.exchanges, _exchanges);
      expect(waiting.pileupAccents, _accents);
      expect(recorder.lastEffects, hasLength(1));
      final readback =
          recorder.lastEffects.single as SendUnmatchedCallThenReplay;
      expect(readback.input.call, 'W9QQ');
      expect(readback.input.editRevision, 0);
      expect(readback.replay.delay, const Duration(milliseconds: 500));
      expect(readback.replay.playType, isA<PlayPileup>());
      expect((readback.replay.playType as PlayPileup).calls, _pileup);
      expect(readback.replay.voice.pileupAccents, _accents);
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
      expect(recorder.lastEffects.whereType<DelayedRemoteAudio>(), isEmpty);
      expect(recorder.lastEffects.whereType<UpdateRetryTimer>(), isEmpty);
      expect(recorder.lastEffects.whereType<NotifyIgnoredShortcut>(), isEmpty);
      expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
      expect(recorder.lastEffects.whereType<ClearInput>(), isEmpty);
    });

    test('F5 with a copy matching several callers narrows the round', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'K7ZZ', exchange: '104'),
          pileup: const PileupRound(
            callsigns: _pileup,
            exchanges: _exchanges,
            accents: _accents,
          ),
        ),
        recorder: recorder,
      )..transition(CmdSendHisCall(input: _fields('ZZ')));

      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'ZZ'),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).narrowedCallsigns, ['K7ZZ', 'W7ZZ']);
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect((play.playType as PlayPileup).calls, ['K7ZZ', 'W7ZZ']);
    });

    test('F5 with a copy that matches nobody replays the whole pile-up after '
        'a pause', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _waitingCallCopy(), recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('W9QQ')));

      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'W9QQ'),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).narrowedCallsigns, isNull);
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
      final replay = recorder.lastEffects
          .whereType<DelayedRemoteAudio>()
          .single;
      expect(replay.delay, const Duration(milliseconds: 500));
      expect(replay.playType, isA<PlayPileup>());
      expect((replay.playType as PlayPileup).calls, _pileup);
      expect(
        recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
        RetryTimerPolicy.arm,
      );
    });

    test('the narrowed subset decides a single-character submit', () {
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: _pileup,
            exchanges: _exchanges,
            accents: _accents,
          ),
          narrowedCallsigns: const ['AB4LD', '2M0NZB'],
        ),
      );

      final toState =
          machine.transition(CmdEnter(input: _fields('A'), myExchange: '061'))!
              as SendingMyReport;

      expect(toState.currentCallAnswer, 'AB4LD');
      expect(toState.currentExchangeAnswer, '208');
      expect(toState.accentDir, 'US');
    });

    test('a narrowed subset without the primary falls back to its first '
        'caller', () {
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: _pileup,
            exchanges: _exchanges,
            accents: _accents,
          ),
          narrowedCallsigns: const ['2M0NZB', 'K7ZZ'],
        ),
      );

      final toState =
          machine.transition(CmdEnter(input: _fields('B'), myExchange: '061'))!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.currentExchangeAnswer, '519');
    });

    test('a single character selecting the last letter wins the round', () {
      final machine = _machine(initial: _waitingCallCopy());

      final toState =
          machine.transition(CmdEnter(input: _fields('B'), myExchange: '061'))!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.currentExchangeAnswer, '519');
      expect(toState.accentDir, 'UK');
      expect(toState.submitCall, 'B');
    });

    test('a narrowed subset miss falls back to the full group', () {
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: _pileup,
            exchanges: _exchanges,
            accents: _accents,
          ),
          narrowedCallsigns: const ['K7ZZ', 'W7ZZ'],
        ),
      );

      final toState =
          machine.transition(CmdEnter(input: _fields('ZB'), myExchange: '061'))!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.currentExchangeAnswer, '519');
    });

    test('an exact callsign outside the narrowed subset still wins', () {
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: _pileup,
            exchanges: _exchanges,
            accents: _accents,
          ),
          narrowedCallsigns: const ['K7ZZ', 'W7ZZ'],
        ),
      );

      final toState =
          machine.transition(
                CmdEnter(input: _fields('AB4LD'), myExchange: '061'),
              )!
              as SendingMyReport;

      expect(toState.currentCallAnswer, 'AB4LD');
    });

    test('a legacy pile-up whose competitor lacks an exchange keeps the '
        'no-match semantics', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: ['AB4LD', 'K7ZZ'],
            exchanges: {'AB4LD': '208'},
            accents: _accents,
          ),
        ),
        recorder: recorder,
      );

      final toState = machine.transition(
        CmdEnter(input: _fields('K'), myExchange: '061'),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect(recorder.lastEffects, hasLength(1));
      final readback =
          recorder.lastEffects.single as SendUnmatchedCallThenReplay;
      expect(readback.input.call, 'K');
      expect(readback.replay.playType, isA<PlayPileup>());
      expect((readback.replay.playType as PlayPileup).calls, const [
        'AB4LD',
        'K7ZZ',
      ]);
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
      expect(recorder.lastEffects.whereType<NotifyIgnoredShortcut>(), isEmpty);
    });
  });

  group('HeRepeatingCall', () {
    test('an ambiguous copy while repeating narrows the replay', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);

      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'ZZ'),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).narrowedCallsigns, ['K7ZZ', 'W7ZZ']);
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect((play.playType as PlayPileup).calls, ['K7ZZ', 'W7ZZ']);
    });

    test(
      'a single-caller repeat with nobody else falls back to the primary',
      () {
        final recorder = _Recorder();
        final machine = _machine(
          initial: HeRepeatingCall(
            copied: const QsoPair(call: '2M0NZB', exchange: '519'),
            lastSentCall: 'ZB',
            accentDir: 'UK',
          ),
          recorder: recorder,
        );

        final toState = machine.transition(
          EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'W9QQ'),
        );

        expect(toState, isA<WaitingCallCopy>());
        final next = toState! as WaitingCallCopy;
        expect(next.currentCallAnswer, '2M0NZB');
        expect(next.currentExchangeAnswer, '519');
      },
    );

    test('F5 with a copy that matches nobody leaves the repeat phase for the '
        'original primary and a delayed replay', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('W9QQ')));

      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'W9QQ'),
      );

      expect(toState, isA<WaitingCallCopy>());
      final waiting = toState! as WaitingCallCopy;
      expect(waiting.currentCallAnswer, 'AB4LD');
      expect(waiting.currentExchangeAnswer, '208');
      expect(waiting.narrowedCallsigns, isNull);
      expect(waiting.pileupCallsigns, _pileup);
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
      final replay = recorder.lastEffects
          .whereType<DelayedRemoteAudio>()
          .single;
      expect((replay.playType as PlayPileup).calls, _pileup);
    });

    test('F2 with a partial copy shares the semicolon decision', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);

      final toState =
          machine.transition(
                CmdSendMyExchange(input: _fields('ZB'), myExchange: '061'),
              )!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.currentExchangeAnswer, '519');
      expect(toState.submitCall, 'ZB');
      expect(toState.focusOnComplete, isNull);
      expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
    });

    test('F2 with a copy that matches nobody exits to the full group', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _repeating(), recorder: recorder);

      final toState = machine.transition(
        CmdSendMyExchange(input: _fields('W9QQ'), myExchange: '061'),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).currentCallAnswer, 'AB4LD');
      expect(
        recorder.lastEffects.whereType<DelayedRemoteAudio>(),
        hasLength(1),
      );
    });
  });

  group('E1 and E2 fixed scenarios', () {
    test('E1 unmatched Enter reads the drawn call back from WaitingCallCopy '
        'and repeats from HeRepeatingCall', () {
      final waitingRecorder = _Recorder();
      final waiting = _machine(
        initial: _e1Waiting(),
        recorder: waitingRecorder,
        questionIndex: () => 17,
      );
      final transitioned = waiting.transition(
        CmdEnter(input: _fields('DK2KK'), myExchange: '33'),
      );
      expect(transitioned, isA<WaitingCallCopy>());
      final restore = transitioned! as WaitingCallCopy;
      expect(restore.currentCallAnswer, 'DO2SBS');
      expect(restore.currentExchangeAnswer, '1758');
      expect(restore.pileupCallsigns, _e1Calls);
      expect(restore.pileup.exchanges, _e1Exchanges);
      expect(restore.pileupAccents, _e1Accents);
      expect(restore.narrowedCallsigns, isNull);
      expect(waitingRecorder.lastEffects, hasLength(1));
      final waitingEffect =
          waitingRecorder.lastEffects.single as SendUnmatchedCallThenReplay;
      expect(waitingEffect.input.call, 'DK2KK');
      expect(waitingEffect.input.exchange, '');
      expect(waitingEffect.replay.delay, const Duration(milliseconds: 500));
      expect((waitingEffect.replay.playType as PlayPileup).calls, _e1Calls);
      expect(waitingEffect.replay.voice.pileupAccents, _e1Accents);
      expect(
        waitingRecorder.lastEffects.whereType<NotifyIgnoredShortcut>(),
        isEmpty,
      );

      final repeatingRecorder = _Recorder();
      final repeating = _machine(
        initial: _e1Repeating(),
        recorder: repeatingRecorder,
        questionIndex: () => 17,
      );
      final restored = repeating.transition(
        CmdEnter(input: _fields('DK2KK'), myExchange: '33'),
      );
      expect(restored, isA<WaitingCallCopy>());
      final restoredWaiting = restored! as WaitingCallCopy;
      expect(restoredWaiting.currentCallAnswer, 'DO2SBS');
      expect(restoredWaiting.currentExchangeAnswer, '1758');
      expect(restoredWaiting.pileupCallsigns, _e1Calls);
      expect(restoredWaiting.narrowedCallsigns, isNull);
      expect(repeatingRecorder.lastEffects, hasLength(1));
      final repeatingEffect =
          repeatingRecorder.lastEffects.single as SendUnmatchedCallThenReplay;
      expect(repeatingEffect.input.call, 'DK2KK');
      expect((repeatingEffect.replay.playType as PlayPileup).calls, _e1Calls);
      expect(repeatingRecorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
      expect(
        repeatingRecorder.lastEffects.whereType<NotifyIgnoredShortcut>(),
        isEmpty,
      );
    });

    test('E2 a missed Enter still lets the operator copy and work K8LS', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: _e2Waiting(),
        recorder: recorder,
        questionIndex: () => 3,
      );

      final missed = machine.transition(
        CmdEnter(input: _fields('KK3K'), myExchange: '1'),
      );
      expect(missed, isA<WaitingCallCopy>());
      expect((missed! as WaitingCallCopy).pileupCallsigns, _e2Calls);
      expect((missed as WaitingCallCopy).narrowedCallsigns, isNull);
      expect(recorder.lastEffects, hasLength(1));
      expect(recorder.lastEffects.single, isA<SendUnmatchedCallThenReplay>());

      final sent = machine.transition(CmdSendHisCall(input: _fields('S')));
      expect(sent, isA<WaitingCallCopy>());
      final hisCallAudio = recorder.lastEffects.whereType<PlayMyAudio>().single;
      expect(hisCallAudio.spec, isA<MyHisCall>());
      expect((hisCallAudio.spec as MyHisCall).call, 'S');

      final repeated =
          machine.transition(
                EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'S'),
              )!
              as HeRepeatingCall;
      expect(repeated.currentCallAnswer, 'K8LS');
      expect(repeated.currentExchangeAnswer, '1782');
      expect(repeated.accentDir, 'DE');
      expect(repeated.pileupCallsigns, _e2Calls);

      final report =
          machine.transition(
                CmdEnter(input: _fields('K8LS'), myExchange: '59 001'),
              )!
              as SendingMyReport;
      expect(report.currentCallAnswer, 'K8LS');
      expect(report.currentExchangeAnswer, '1782');
      expect(report.submitCall, 'K8LS');
      expect(report.accentDir, 'DE');
      expect(report.includeCall, isTrue);
      expect(report.focusOnComplete, QsoFocusTarget.exchange);

      final waitingHisExchange =
          machine.transition(
                EvtTxCompleted(kind: TxKind.report, sentCall: 'K8LS'),
              )!
              as WaitingHisExchange;
      expect(waitingHisExchange.currentCallAnswer, 'K8LS');
      expect(waitingHisExchange.currentExchangeAnswer, '1782');
      expect(waitingHisExchange.lastSentCall, 'K8LS');
      expect(
        recorder.lastEffects.whereType<MoveFocus>().single.target,
        QsoFocusTarget.exchange,
      );

      final signing =
          machine.transition(
                CmdEnter(
                  input: const InputSnapshot(call: 'K8LS', exchange: '1782'),
                  myExchange: '59 001',
                ),
              )!
              as SigningOff;
      expect(signing.currentCallAnswer, 'K8LS');
      expect(signing.currentExchangeAnswer, '1782');
      expect(signing.submitCall, 'K8LS');
      expect(signing.submitExchange, '1782');
      expect(signing.correctedCall, isNull);
      final commit = recorder.lastEffects.whereType<CommitQso>().single;
      expect(commit.correctCall, 'K8LS');
      expect(commit.correctExchange, '1782');
      expect(commit.submitCall, 'K8LS');
      expect(commit.submitExchange, '1782');
      expect(recorder.lastEffects.whereType<CommitQso>(), hasLength(1));
    });
  });

  group('single-caller rounds', () {
    test('a submit that matches nobody keeps the original correction path', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _singleCaller(), recorder: recorder);

      final toState =
          machine.transition(
                CmdEnter(input: _fields('W9QQ'), myExchange: '061'),
              )!
              as SendingMyReport;

      expect(toState.currentCallAnswer, 'AB4LD');
      expect(toState.currentExchangeAnswer, '208');
      expect(toState.submitCall, 'W9QQ');
      expect(toState.includeCall, isTrue);
      expect(toState.accentDir, 'US');
      expect(recorder.lastEffects.whereType<DelayedRemoteAudio>(), isEmpty);
    });

    test('F5 with a copy that matches nobody replays instead of advancing', () {
      final recorder = _Recorder();
      final machine = _machine(initial: _singleCaller(), recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('W9QQ')));

      final toState = machine.transition(
        EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'W9QQ'),
      );

      expect(toState, isA<WaitingCallCopy>());
      expect((toState! as WaitingCallCopy).currentCallAnswer, 'AB4LD');
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayCall>());
      expect(
        recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
        RetryTimerPolicy.arm,
      );
    });

    test('F2 with a copy that matches nobody reports to the only caller', () {
      final recorder = _Recorder();
      final machine = _machine(
        initial: _repeatingSingleCaller(),
        recorder: recorder,
      );

      final toState =
          machine.transition(
                CmdSendMyExchange(input: _fields('W9QQ'), myExchange: '061'),
              )!
              as SendingMyReport;

      expect(toState.currentCallAnswer, '2M0NZB');
      expect(toState.currentExchangeAnswer, '519');
      expect(toState.submitCall, 'W9QQ');
      expect(toState.includeCall, isTrue);
      expect(toState.accentDir, 'UK');
    });
  });

  group('diagnostic samples and acceptance matrix', () {
    test('T selects SP2BYT for Enter, semicolon and F5', () {
      for (final command in <QsoCommand>[
        CmdEnter(input: _fields('T'), myExchange: '002'),
        CmdSendCallAndMyExchange(input: _fields('T'), myExchange: '002'),
      ]) {
        final recorder = _Recorder();
        final machine = _machine(initial: _questionTwo(), recorder: recorder);
        final toState = machine.transition(command)! as SendingMyReport;
        expect(toState.currentCallAnswer, 'SP2BYT');
        expect(toState.currentExchangeAnswer, '2718');
        expect(toState.accentDir, 'US');
        expect(toState.submitCall, 'T');
        expect(toState.includeCall, isTrue);

        machine.transition(EvtTxCompleted(kind: TxKind.report, sentCall: 'T'));
        final reply = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
        expect(reply.playType, isA<PlayCallExchange>());
        expect((reply.playType as PlayCallExchange).call, 'SP2BYT');
        expect((reply.playType as PlayCallExchange).exchangeToPlay, '2718');
        expect(reply.accentDir, 'US');
      }

      final recorder = _Recorder();
      final machine = _machine(initial: _questionTwo(), recorder: recorder)
        ..transition(CmdSendHisCall(input: _fields('T')));
      final repeated =
          machine.transition(
                EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'T'),
              )!
              as HeRepeatingCall;
      expect(repeated.currentCallAnswer, 'SP2BYT');
      expect(repeated.currentExchangeAnswer, '2718');
      expect(repeated.accentDir, 'US');
      expect(repeated.lastSentCall, 'T');
      final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
      expect(play.playType, isA<PlayCall>());
      expect((play.playType as PlayCall).callToPlay, 'SP2BYT');
    });

    test('N selects JA1DVN for Enter and F5', () {
      final report =
          _machine(initial: _questionFive())
                  .transition(CmdEnter(input: _fields('N'), myExchange: '002'))!
              as SendingMyReport;
      expect(report.currentCallAnswer, 'JA1DVN');
      expect(report.currentExchangeAnswer, '1350');
      expect(report.accentDir, 'JP');
      expect(report.submitCall, 'N');

      final machine = _machine(initial: _questionFive())
        ..transition(CmdSendHisCall(input: _fields('N')));
      final repeated =
          machine.transition(
                EvtTxCompleted(kind: TxKind.hisCall, sentCall: 'N'),
              )!
              as HeRepeatingCall;
      expect(repeated.currentCallAnswer, 'JA1DVN');
      expect(repeated.currentExchangeAnswer, '1350');
      expect(repeated.accentDir, 'JP');
    });

    test('K, I, V and 9 each select their caller regardless of order', () {
      const expected = {
        'K': 'K9JWV',
        'I': 'W6EFI',
        'V': 'K9JWV',
        '9': '9A44FF',
      };
      for (final entry in expected.entries) {
        final report =
            _machine(initial: _questionTwo()).transition(
                  CmdEnter(input: _fields(entry.key), myExchange: '1'),
                )!
                as SendingMyReport;
        expect(report.currentCallAnswer, entry.value, reason: entry.key);
      }

      final reversed = WaitingCallCopy(
        copied: const QsoPair(call: 'SP2BYT', exchange: '2718'),
        pileup: const PileupRound(
          callsigns: ['SP2BYT', 'K9JWV', '9A44FF', 'W6EFI'],
          exchanges: _questionTwoExchanges,
          accents: _questionTwoAccents,
        ),
      );
      final report =
          _machine(initial: reversed)
                  .transition(CmdEnter(input: _fields('I'), myExchange: '1'))!
              as SendingMyReport;
      expect(report.currentCallAnswer, 'W6EFI');
    });

    test('Y, Q and a long wrong copy never report or advance', () {
      for (final input in const ['Y', 'Q', 'W9QQZZ']) {
        final recorder = _Recorder();
        final toState = _machine(
          initial: _questionTwo(),
          recorder: recorder,
        ).transition(CmdEnter(input: _fields(input), myExchange: '1'));

        expect(toState, isA<WaitingCallCopy>(), reason: input);
        expect((toState! as WaitingCallCopy).narrowedCallsigns, isNull);
        expect(recorder.lastEffects, hasLength(1), reason: input);
        final readback =
            recorder.lastEffects.single as SendUnmatchedCallThenReplay;
        expect(readback.input.call, input, reason: input);
        expect(readback.replay.playType, isA<PlayPileup>(), reason: input);
        expect((readback.replay.playType as PlayPileup).calls, const [
          'W6EFI',
          '9A44FF',
          'K9JWV',
          'SP2BYT',
        ], reason: input);
        expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
        expect(recorder.lastEffects.whereType<DelayedRemoteAudio>(), isEmpty);
        expect(
          recorder.lastEffects.whereType<NotifyIgnoredShortcut>(),
          isEmpty,
          reason: input,
        );
      }
    });

    test('T ties three callers and YT then selects SP2BYT', () {
      final narrowed = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'SP2BYT', exchange: '2718'),
          pileup: const PileupRound(
            callsigns: ['SP2BYT', 'K9JVT', 'T1ABC'],
            exchanges: {'SP2BYT': '2718', 'K9JVT': '104', 'T1ABC': '305'},
            accents: {'SP2BYT': 'US', 'K9JVT': 'US', 'T1ABC': 'US'},
          ),
        ),
      );

      final narrowedState =
          narrowed.transition(CmdEnter(input: _fields('T'), myExchange: '1'))!
              as WaitingCallCopy;
      expect(narrowedState.narrowedCallsigns, ['SP2BYT', 'K9JVT', 'T1ABC']);

      final report =
          narrowed.transition(CmdEnter(input: _fields('YT'), myExchange: '1'))!
              as SendingMyReport;
      expect(report.currentCallAnswer, 'SP2BYT');
    });

    test('a caller whose first and last letters are both T counts once', () {
      final result = _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'AB4LD', exchange: '208'),
          pileup: const PileupRound(
            callsigns: ['AB4LD', 'T1T'],
            exchanges: {'AB4LD': '208', 'T1T': '305'},
            accents: {'AB4LD': 'US', 'T1T': 'US'},
          ),
        ),
      ).transition(CmdEnter(input: _fields('T'), myExchange: '1'));

      final report = result! as SendingMyReport;
      expect(report.currentCallAnswer, 'T1T');
    });

    test('AGN restores the full group before the next single letter', () {
      final machine = _machine(
        initial: _waitingCallCopy().withNarrowedCallsigns(const [
          'AB4LD',
          '2M0NZB',
        ]),
      );

      final restored = machine.transition(CmdAgain())! as WaitingCallCopy;
      expect(restored.narrowedCallsigns, isNull);

      final report =
          machine.transition(CmdEnter(input: _fields('K'), myExchange: '1'))!
              as SendingMyReport;
      expect(report.currentCallAnswer, 'K7ZZ');
    });

    test('slash modifiers, case and whitespace follow the same rule', () {
      final pileup = WaitingCallCopy(
        copied: const QsoPair(call: 'AB4LD', exchange: '208'),
        pileup: const PileupRound(
          callsigns: ['AB4LD', '2E0KDT/P'],
          exchanges: {'AB4LD': '208', '2E0KDT/P': '519'},
          accents: {'AB4LD': 'US', '2E0KDT/P': 'UK'},
        ),
      );

      final report =
          _machine(initial: pileup)
                  .transition(CmdEnter(input: _fields(' t '), myExchange: '1'))!
              as SendingMyReport;
      expect(report.currentCallAnswer, '2E0KDT/P');
      expect(report.submitCall, ' t ');

      final recorder = _Recorder();
      final missed = _machine(
        initial: pileup,
        recorder: recorder,
      ).transition(CmdEnter(input: _fields('P'), myExchange: '1'));
      expect(missed, isA<WaitingCallCopy>());
      expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
    });

    test('semicolon in a multi-station repeat shares the decision', () {
      final report =
          _machine(initial: _repeating()).transition(
                CmdSendCallAndMyExchange(input: _fields('ZB'), myExchange: '1'),
              )!
              as SendingMyReport;
      expect(report.currentCallAnswer, '2M0NZB');
      expect(report.currentExchangeAnswer, '519');
      expect(report.accentDir, 'UK');
      expect(report.focusOnComplete, isNull);
    });

    test('the decision emits a structured contest.match event', () {
      final logger = AppLogger.memoryBacked();
      installLogger(logger);
      addTearDown(() => installLogger(AppLogger.consoleOnly()));

      _machine(
        initial: _questionFive(),
        questionIndex: () => 5,
      ).transition(CmdEnter(input: _fields('N'), myExchange: '1'));

      final event = logger.diagnosticLines.firstWhere(
        (line) => line.contains('contest.match'),
      );
      expect(event, contains('question=5'));
      expect(event, contains('phase="waitingCallCopy"'));
      expect(event, contains('operation="enter"'));
      expect(event, contains('input="N"'));
      expect(event, contains('scope="full"'));
      expect(event, contains('baseLastLetter'));
      expect(event, contains('result="partial"'));
      expect(event, contains('targetCall="JA1DVN"'));
      expect(event, contains('exchange="1350"'));
      expect(event, contains('accent="JP"'));
      expect(event, contains('action="sendReport"'));
    });

    test('an ambiguous decision logs the per-caller basis', () {
      final logger = AppLogger.memoryBacked();
      installLogger(logger);
      addTearDown(() => installLogger(AppLogger.consoleOnly()));

      _machine(
        initial: WaitingCallCopy(
          copied: const QsoPair(call: 'SP2BYT', exchange: '2718'),
          pileup: const PileupRound(
            callsigns: ['SP2BYT', 'K9JVT', 'T1ABC'],
            exchanges: {'SP2BYT': '2718', 'K9JVT': '104', 'T1ABC': '305'},
            accents: {'SP2BYT': 'US', 'K9JVT': 'US', 'T1ABC': 'US'},
          ),
        ),
        questionIndex: () => 2,
      ).transition(CmdEnter(input: _fields('T'), myExchange: '1'));

      final event = logger.diagnosticLines.firstWhere(
        (line) => line.contains('contest.match'),
      );
      expect(event, contains('result="ambiguous"'));
      expect(event, contains('action="replaySubset"'));
      expect(event, contains('SP2BYT: baseLastLetter'));
      expect(event, contains('K9JVT: baseLastLetter'));
      expect(event, contains('T1ABC: fullFirstLetter'));
      expect(event, isNot(contains('targetCall=')));
    });

    test(
      'a missed Enter logs an empty hit list and sendInputThenReplayAll',
      () {
        final logger = AppLogger.memoryBacked();
        installLogger(logger);
        addTearDown(() => installLogger(AppLogger.consoleOnly()));

        _machine(
          initial: _questionFive(),
          questionIndex: () => 5,
        ).transition(CmdEnter(input: _fields('Y'), myExchange: '1'));

        final events = logger.diagnosticLines
            .where((line) => line.contains('contest.match'))
            .toList();
        expect(events, hasLength(1));
        final event = events.single;
        expect(event, contains('result="none"'));
        expect(event, contains('hits="[]"'));
        expect(event, contains('basis="{}"'));
        expect(event, contains('action="sendInputThenReplayAll"'));
        expect(event, isNot(contains('targetCall=')));
      },
    );

    test('a missed semicolon keeps the replayAll action', () {
      final logger = AppLogger.memoryBacked();
      installLogger(logger);
      addTearDown(() => installLogger(AppLogger.consoleOnly()));

      _machine(initial: _questionFive(), questionIndex: () => 5).transition(
        CmdSendCallAndMyExchange(input: _fields('Y'), myExchange: '1'),
      );

      final event = logger.diagnosticLines.firstWhere(
        (line) => line.contains('contest.match'),
      );
      expect(event, contains('result="none"'));
      expect(event, contains('action="replayAll"'));
    });

    test('a subset miss records both searches in order', () {
      final logger = AppLogger.memoryBacked();
      installLogger(logger);
      addTearDown(() => installLogger(AppLogger.consoleOnly()));

      _machine(
        initial: _waitingCallCopy().withNarrowedCallsigns(const [
          'K7ZZ',
          'W7ZZ',
        ]),
        questionIndex: () => 2,
      ).transition(CmdEnter(input: _fields('ZB'), myExchange: '1'));

      final event = logger.diagnosticLines.firstWhere(
        (line) => line.contains('contest.match'),
      );
      expect(event, contains('scope="full"'));
      expect(event, contains('searchOrder="[subset, full]"'));
      expect(event, contains('result="partial"'));
      expect(event, contains('targetCall="2M0NZB"'));
    });
  });

  test('a phase the Run machine does not own is logged as dropped', () {
    final transitions =
        <Transition<SingleCallRunState, QsoCommand, List<QsoEffect>>>[];
    final machine = initSingleCallRunStateMachine(
      initialState: SpListeningCq(
        copied: const QsoPair(call: 'A1AAA', exchange: '007'),
      ),
      transitionListener: transitions.add,
    );

    expect(machine.transition(CmdWipe()), isNull);
    expect(transitions, hasLength(1));
    expect(
      transitions.single,
      isNot(
        isA<TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>>(),
      ),
    );
    expect(machine.currentState, isA<SpListeningCq>());
  });
}

const _questionTwoExchanges = {
  'W6EFI': '1687',
  '9A44FF': '1989',
  'K9JWV': '2463',
  'SP2BYT': '2718',
};
const _questionTwoAccents = {
  'W6EFI': 'US',
  '9A44FF': 'US',
  'K9JWV': 'US',
  'SP2BYT': 'US',
};

WaitingCallCopy _questionTwo() => WaitingCallCopy(
  copied: const QsoPair(call: 'W6EFI', exchange: '1687'),
  pileup: const PileupRound(
    callsigns: ['W6EFI', '9A44FF', 'K9JWV', 'SP2BYT'],
    exchanges: _questionTwoExchanges,
    accents: _questionTwoAccents,
  ),
);

WaitingCallCopy _questionFive() => WaitingCallCopy(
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

HeRepeatingCall _e1Repeating() => HeRepeatingCall(
  copied: const QsoPair(call: 'DO2SBS', exchange: '1758'),
  lastSentCall: 'DK2FK',
  pileup: const PileupRound(
    callsigns: _e1Calls,
    exchanges: _e1Exchanges,
    accents: _e1Accents,
  ),
  accentDir: 'DE',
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

// region fixtures

QsoStateMachine _machine({
  required SingleCallRunState initial,
  _Recorder? recorder,
  int Function()? questionIndex,
}) {
  return initSingleCallRunStateMachine(
    initialState: initial,
    questionIndex: questionIndex,
    transitionListener: (transition) {
      if (transition
          is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
        recorder?.add(transition.to, transition.sideEffect ?? const []);
      }
    },
  );
}

WaitingCallCopy _waitingCallCopy() => WaitingCallCopy(
  copied: const QsoPair(call: 'AB4LD', exchange: '208'),
  pileup: const PileupRound(
    callsigns: _pileup,
    exchanges: _exchanges,
    accents: _accents,
  ),
);

HeRepeatingCall _repeating() => HeRepeatingCall(
  copied: const QsoPair(call: '2M0NZB', exchange: '519'),
  lastSentCall: 'ZB',
  pileup: const PileupRound(
    callsigns: _pileup,
    exchanges: _exchanges,
    accents: _accents,
  ),
  accentDir: 'UK',
);

WaitingCallCopy _singleCaller() => WaitingCallCopy(
  copied: const QsoPair(call: 'AB4LD', exchange: '208'),
  pileup: const PileupRound(
    callsigns: ['AB4LD'],
    exchanges: {'AB4LD': '208'},
    accents: {'AB4LD': 'US'},
  ),
);

HeRepeatingCall _repeatingSingleCaller() => HeRepeatingCall(
  copied: const QsoPair(call: '2M0NZB', exchange: '519'),
  lastSentCall: '2M0NZB',
  pileup: const PileupRound(
    callsigns: ['2M0NZB'],
    exchanges: {'2M0NZB': '519'},
    accents: {'2M0NZB': 'UK'},
  ),
  accentDir: 'UK',
);

HeAskingMyExchange _asking() => HeAskingMyExchange(
  copied: const QsoPair(call: 'AB4LD', exchange: '208'),
  lastSentCall: 'AB4LD',
  isPlayMyCall: false,
  accentDir: 'US',
);

SendingMyReport _reporting() => SendingMyReport(
  copied: const QsoPair(call: 'SB100SSA', exchange: '806'),
  draft: const MyReportDraft(
    submitCall: 'SB100SSA',
    myExchange: '061',
    includeCall: true,
  ),
  returnState: _waitingHisExchange(),
  accentDir: 'US',
);

WaitingHisExchange _waitingHisExchange() => WaitingHisExchange(
  copied: const QsoPair(call: 'SB100SSA', exchange: '806'),
  lastSentCall: 'SB100SSA',
  accentDir: 'US',
);

EvtRoundReplaced _roundReplaced({required List<String> calls}) =>
    EvtRoundReplaced(
      nextAnswer: ContestAnswer(
        callSign: calls.first,
        exchange: '59 004',
        pileup: PileupRound(callsigns: calls),
        mode: TrainingMode.pileup,
      ),
      pileupAccents: {
        for (final (index, call) in calls.indexed)
          call: index.isEven ? 'US' : 'UK',
      },
      reason: RoundReplaceReason.nextCall,
    );

class _Recorder {
  final List<({SingleCallRunState to, List<QsoEffect> effects})> transitions =
      [];

  void add(SingleCallRunState to, List<QsoEffect> effects) {
    transitions.add((to: to, effects: effects));
  }

  List<QsoEffect> get lastEffects => transitions.last.effects;
}

// endregion
