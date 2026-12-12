import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';

class _StateA;

class _StateB;

class _Event;

class _OtherEvent;

void main() {
  test('the initial state is used as given', () {
    final machine = StateMachine<Object, Object, String>.create((builder) {
      builder
        ..initialState = _StateA()
        ..onTransition((transition) {});
    });

    expect(machine.currentState, isA<_StateA>());
  });

  test('an unregistered event type is reported as an invalid transition', () {
    final transitions = <Transition<Object, Object, String>>[];
    final machine = StateMachine<Object, Object, String>.create((builder) {
      builder
        ..initialState = _StateA()
        ..state(_StateA, (definition) {
          definition.on(
            _Event,
            (state, event) => definition.transitionTo(_StateB(), 'only'),
          );
        })
        ..onTransition(transitions.add);
    });

    final result = machine.transition(_OtherEvent());

    expect(result, isNull);
    expect(machine.currentState, isA<_StateA>());
    expect(transitions, hasLength(1));
    expect(
      transitions.single,
      isNot(isA<TransitionValid<Object, Object, String>>()),
    );
    expect(transitions.single.from, isA<_StateA>());
    expect(transitions.single.event, isA<_OtherEvent>());
    expect(transitions.single.sideEffect, isNull);
  });

  test('a state without a definition drops the event instead of throwing', () {
    final transitions = <Transition<Object, Object, String>>[];
    final machine = StateMachine<Object, Object, String>.create((builder) {
      builder
        ..initialState = _StateA()
        ..state(_StateA, (definition) {
          definition.on(
            _Event,
            (state, event) => definition.transitionTo(_StateB(), 'to-b'),
          );
        })
        ..onTransition(transitions.add);
    });

    expect(machine.transition(_Event()), isA<_StateB>());
    transitions.clear();

    // `_StateB` was never registered, so it has no handler map at all.
    expect(machine.transition(_Event()), isNull);
    expect(machine.currentState, isA<_StateB>());
    expect(transitions, hasLength(1));
    expect(transitions.single.from, isA<_StateB>());
    expect(
      transitions.single,
      isNot(isA<TransitionValid<Object, Object, String>>()),
    );
  });

  test('a valid transition carries the previous state, the next one and the '
      'side effect', () {
    final transitions = <Transition<Object, Object, List<String>>>[];
    final machine = StateMachine<Object, Object, List<String>>.create((
      builder,
    ) {
      builder
        ..initialState = _StateA()
        ..state(_StateA, (definition) {
          definition.on(
            _Event,
            (state, event) => definition.transitionTo(_StateB(), const ['one']),
          );
        })
        ..onTransition(transitions.add);
    });

    final toState = machine.transition(_Event());

    expect(toState, isA<_StateB>());
    final valid =
        transitions.single as TransitionValid<Object, Object, List<String>>;
    expect(valid.from, isA<_StateA>());
    expect(valid.to, isA<_StateB>());
    expect(valid.event, isA<_Event>());
    expect(valid.sideEffect, ['one']);
  });

  test('dispose drops the listeners so no further transition is reported', () {
    final transitions = <Transition<Object, Object, String>>[];
    final machine = StateMachine<Object, Object, String>.create((builder) {
      builder
        ..initialState = _StateA()
        ..state(_StateA, (definition) {
          definition.on(
            _Event,
            (state, event) => definition.transitionTo(_StateB(), null),
          );
        })
        ..onTransition(transitions.add);
    });

    final disposed = machine..dispose();

    expect(disposed.transition(_OtherEvent()), isNull);
    expect(transitions, isEmpty);
  });

  test('building without an initial state fails loudly', () {
    expect(
      () => StateMachine<Object, Object, String>.create((builder) {
        builder.onTransition((transition) {});
      }),
      throwsA(isA<Exception>()),
    );
  });
}
