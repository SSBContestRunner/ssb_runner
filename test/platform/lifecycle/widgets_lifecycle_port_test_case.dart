import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/platform/lifecycle/widgets_lifecycle_port.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('forwards every lifecycle phase and stops after detach', () {
    final phases = <AppLifecyclePhase>[];
    final port = WidgetsAppLifecyclePort()
      ..attach(onPhase: phases.add, onKey: (_) => true);
    addTearDown(port.detach);

    for (final state in AppLifecycleState.values) {
      WidgetsBinding.instance.handleAppLifecycleStateChanged(state);
      expect(phases.last, _phaseFor(state));
    }

    final before = phases.length;
    port.detach();
    WidgetsBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.paused,
    );

    expect(phases, hasLength(before));
  });

  test('routes hardware keys to the attached handler only', () {
    final received = <KeyEvent>[];
    var handled = false;
    final port = WidgetsAppLifecyclePort()
      ..attach(
        onPhase: (_) {},
        onKey: (event) {
          received.add(event);
          return handled;
        },
      );
    addTearDown(port.detach);

    final down = _keyDown();
    expect(ServicesBinding.instance.keyboard.handleKeyEvent(down), isFalse);
    expect(received, <KeyEvent>[down]);

    handled = true;
    expect(ServicesBinding.instance.keyboard.handleKeyEvent(down), isTrue);

    port.detach();
    final other = _keyDown(LogicalKeyboardKey.keyB, PhysicalKeyboardKey.keyB);
    expect(ServicesBinding.instance.keyboard.handleKeyEvent(other), isFalse);
    expect(received, hasLength(2));

    ServicesBinding.instance.keyboard
      ..handleKeyEvent(
        _keyUp(LogicalKeyboardKey.keyB, PhysicalKeyboardKey.keyB),
      )
      ..handleKeyEvent(
        _keyUp(LogicalKeyboardKey.keyA, PhysicalKeyboardKey.keyA),
      );
  });
}

AppLifecyclePhase _phaseFor(AppLifecycleState state) => switch (state) {
  AppLifecycleState.resumed => AppLifecyclePhase.resumed,
  AppLifecycleState.inactive => AppLifecyclePhase.inactive,
  AppLifecycleState.paused => AppLifecyclePhase.paused,
  AppLifecycleState.hidden => AppLifecyclePhase.hidden,
  AppLifecycleState.detached => AppLifecyclePhase.detached,
};

KeyDownEvent _keyDown([
  LogicalKeyboardKey logical = LogicalKeyboardKey.keyA,
  PhysicalKeyboardKey physical = PhysicalKeyboardKey.keyA,
]) {
  return KeyDownEvent(
    physicalKey: physical,
    logicalKey: logical,
    timeStamp: Duration.zero,
  );
}

KeyUpEvent _keyUp(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) {
  return KeyUpEvent(
    physicalKey: physical,
    logicalKey: logical,
    timeStamp: Duration.zero,
  );
}
