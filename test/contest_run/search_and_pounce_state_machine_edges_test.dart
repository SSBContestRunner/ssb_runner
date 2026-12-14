import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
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
  test('a replacement question replays the next CQ while listening', () {
    final recorder = _Recorder();
    final machine = _machine(recorder: recorder);

    final toState = machine.transition(_roundReplaced('B2BBB'));

    expect(toState, isA<SpListeningCq>());
    expect((toState! as SpListeningCq).currentCallAnswer, 'B2BBB');
    final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
    expect((play.playType as PlaySearchAndPounce).call, 'B2BBB');
    expect(play.resetStream, isTrue);
    expect(
      recorder.lastEffects.whereType<UpdateRetryTimer>().single.policy,
      RetryTimerPolicy.arm,
    );
  });

  test('a locked accent flows from listening through reply and commit', () {
    final recorder = _Recorder();
    final machine = initSearchAndPounceRunStateMachine(
      initialState: SpListeningCq(
        currentCallAnswer: 'JA1AAA',
        currentExchangeAnswer: '007',
        accentDir: 'JP',
      ),
      transitionListener: _listener(recorder),
    );

    final waiting =
        machine.transition(CmdEnter(input: _fields('JA1AAA'), myExchange: '1'))!
            as SpWaitingHisExchange;
    expect(waiting.accentDir, 'JP');
    final reply = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
    expect(reply.accentDir, 'JP');

    final signing = machine.transition(
      CmdEnter(input: _fields('JA1AAA', '007'), myExchange: '1'),
    );
    expect(signing, isA<SpSigningOff>());
    expect((signing! as SpSigningOff).accentDir, 'JP');
    expect(recorder.lastEffects.whereType<CommitQso>().single.accentDir, 'JP');
  });

  test('the first CQ replays the caller with its locked accent', () {
    final effects = initialEffectsFor(
      SpListeningCq(
        currentCallAnswer: 'JA1AAA',
        currentExchangeAnswer: '007',
        accentDir: 'JP',
      ),
    );

    final play = effects.whereType<PlayRemoteAudio>().single;
    expect((play.playType as PlaySearchAndPounce).call, 'JA1AAA');
    expect(play.accentDir, 'JP');
  });

  test('a replacement question takes the new caller accent', () {
    final recorder = _Recorder();
    final machine = initSearchAndPounceRunStateMachine(
      initialState: SpListeningCq(
        currentCallAnswer: 'JA1AAA',
        currentExchangeAnswer: '007',
        accentDir: 'JP',
      ),
      transitionListener: _listener(recorder),
    );

    final toState =
        machine.transition(_roundReplaced('B2BBB'))! as SpListeningCq;

    expect(toState.currentCallAnswer, 'B2BBB');
    expect(toState.accentDir, 'UK');
    final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
    expect(play.accentDir, 'UK');
  });

  test('Enter without a callsign replays the CQ instead of pouncing', () {
    final recorder = _Recorder();
    final machine = _machine(recorder: recorder);

    final toState = machine.transition(
      CmdEnter(input: _input, myExchange: '1'),
    );

    expect(toState, isA<SpListeningCq>());
    final play = recorder.lastEffects.whereType<PlayRemoteAudio>().single;
    expect((play.playType as PlaySearchAndPounce).call, 'A1AAA');
    expect(play.resetStream, isFalse);
    expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
  });

  test('a semicolon without a callsign replays the CQ instead of pouncing', () {
    final recorder = _Recorder();
    final machine = _machine(recorder: recorder);

    final toState = machine.transition(
      CmdSendCallAndMyExchange(input: _input, myExchange: '1'),
    );

    expect(toState, isA<SpListeningCq>());
    expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
    expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
  });

  test('F4 without a callsign only plays our own callsign', () {
    final recorder = _Recorder();
    final machine = _machine(recorder: recorder);

    final toState = machine.transition(CmdSendMyCall(input: _input));

    expect(toState, isA<SpListeningCq>());
    expect(
      recorder.lastEffects.whereType<PlayMyAudio>().single.spec,
      isA<MyCall>(),
    );
    expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), isEmpty);
    expect(recorder.lastEffects.whereType<MoveFocus>(), isEmpty);
  });

  test('a replacement question during the answer phase restarts listening', () {
    final recorder = _Recorder();
    final machine = _waiting(recorder: recorder);

    final toState = machine.transition(_roundReplaced('B2BBB'));

    expect(toState, isA<SpListeningCq>());
    expect((toState! as SpListeningCq).currentCallAnswer, 'B2BBB');
    expect(recorder.lastEffects.whereType<PlayRemoteAudio>(), hasLength(1));
  });

  test('F5 without a callsign is reported as an ignored shortcut', () {
    final recorder = _Recorder();
    final machine = _waiting(recorder: recorder);

    final toState = machine.transition(CmdSendHisCall(input: _input));

    expect(toState, isA<SpWaitingHisExchange>());
    final ignored = recorder.lastEffects
        .whereType<NotifyIgnoredShortcut>()
        .single;
    expect(ignored.operation, OperationEvent.hisCall);
    expect(recorder.lastEffects.whereType<PlayMyAudio>(), isEmpty);
  });
}

// region fixtures

QsoStateMachine _machine({_Recorder? recorder}) {
  return initSearchAndPounceRunStateMachine(
    initialState: SpListeningCq(
      currentCallAnswer: 'A1AAA',
      currentExchangeAnswer: '007',
    ),
    transitionListener: _listener(recorder),
  );
}

QsoStateMachine _waiting({_Recorder? recorder}) {
  return _machine(recorder: recorder)
    ..transition(CmdEnter(input: _fields('A1AAA'), myExchange: '1'));
}

QsoTransitionListener _listener(_Recorder? recorder) {
  return (transition) {
    if (transition
        is TransitionValid<SingleCallRunState, QsoCommand, List<QsoEffect>>) {
      recorder?.add(transition.to, transition.sideEffect ?? const []);
    }
  };
}

EvtRoundReplaced _roundReplaced(String call) => EvtRoundReplaced(
  nextAnswer: ContestAnswer(
    callSign: call,
    exchange: '009',
    pileupCallsigns: [call],
    mode: TrainingMode.searchAndPounce,
  ),
  pileupAccents: {call: 'UK'},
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
