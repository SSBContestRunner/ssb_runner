import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HardwareKeyboard.instance.clearState();
  });

  group('单键快捷', () {
    test('分号键发出 hisCallAndMyExchange', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      _press(
        handler,
        LogicalKeyboardKey.semicolon,
        PhysicalKeyboardKey.semicolon,
      );
      await pumpEventQueue();

      expect(operations, [OperationEvent.hisCallAndMyExchange]);
    });

    test('回车提交、Esc 停止，空格不派发操作', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      _press(handler, LogicalKeyboardKey.enter, PhysicalKeyboardKey.enter);
      _press(handler, LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape);
      _press(handler, LogicalKeyboardKey.space, PhysicalKeyboardKey.space);
      await pumpEventQueue();

      expect(operations, [OperationEvent.submit, OperationEvent.cancel]);
    });

    test('全局处理器对 Space 返回 false 且不派发操作', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      for (final event in const [
        KeyDownEvent(
          logicalKey: LogicalKeyboardKey.space,
          physicalKey: PhysicalKeyboardKey.space,
          timeStamp: Duration.zero,
        ),
        KeyRepeatEvent(
          logicalKey: LogicalKeyboardKey.space,
          physicalKey: PhysicalKeyboardKey.space,
          timeStamp: Duration.zero,
        ),
        KeyUpEvent(
          logicalKey: LogicalKeyboardKey.space,
          physicalKey: PhysicalKeyboardKey.space,
          timeStamp: Duration.zero,
        ),
      ]) {
        expect(handler.onKeyEvent(event), isFalse);
      }
      await pumpEventQueue();
      expect(operations, isEmpty);
    });
  });

  group('修饰键', () {
    test('分号键按住 Shift 时不派发', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      _holdModifier(
        LogicalKeyboardKey.shiftLeft,
        PhysicalKeyboardKey.shiftLeft,
      );
      _press(
        handler,
        LogicalKeyboardKey.semicolon,
        PhysicalKeyboardKey.semicolon,
      );
      await pumpEventQueue();

      expect(operations, isEmpty);
      HardwareKeyboard.instance.clearState();
    });

    test('逻辑键为冒号时按物理键识别', () async {
      // 某些布局把同一个物理键报成 `:`；无修饰键时物理键兜底仍表示分号。
      HardwareKeyboard.instance.clearState();
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      _press(handler, LogicalKeyboardKey.colon, PhysicalKeyboardKey.semicolon);
      await pumpEventQueue();

      expect(operations, [OperationEvent.hisCallAndMyExchange]);
    });

    test('Ctrl / Cmd / Alt + 分号键被忽略', () async {
      for (final modifier in [
        (LogicalKeyboardKey.controlLeft, PhysicalKeyboardKey.controlLeft),
        (LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft),
        (LogicalKeyboardKey.altLeft, PhysicalKeyboardKey.altLeft),
      ]) {
        final handler = KeyEventHandler();
        final operations = <OperationEvent>[];
        handler.operationEventStream.listen(operations.add);

        _holdModifier(modifier.$1, modifier.$2);
        _press(
          handler,
          LogicalKeyboardKey.semicolon,
          PhysicalKeyboardKey.semicolon,
        );
        await pumpEventQueue();

        expect(operations, isEmpty, reason: '${modifier.$1.debugName} + ;');
        HardwareKeyboard.instance.clearState();
      }
    });

    test('Shift + 回车不提交', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      _holdModifier(
        LogicalKeyboardKey.shiftLeft,
        PhysicalKeyboardKey.shiftLeft,
      );
      _press(handler, LogicalKeyboardKey.enter, PhysicalKeyboardKey.enter);
      await pumpEventQueue();

      expect(operations, isEmpty);
    });
  });

  test('长按产生的 KeyRepeatEvent 不再派发', () async {
    final handler = KeyEventHandler();
    final operations = <OperationEvent>[];
    handler.operationEventStream.listen(operations.add);

    _press(
      handler,
      LogicalKeyboardKey.semicolon,
      PhysicalKeyboardKey.semicolon,
    );
    handler.onKeyEvent(
      const KeyRepeatEvent(
        logicalKey: LogicalKeyboardKey.semicolon,
        physicalKey: PhysicalKeyboardKey.semicolon,
        timeStamp: Duration.zero,
      ),
    );
    await pumpEventQueue();

    expect(operations, [OperationEvent.hisCallAndMyExchange]);
  });

  test('the physical semicolon key still consumes an auto-repeat', () async {
    // A layout may report `:` for the same physical key; the repeat branch
    // must fall back to the physical key instead of letting the event escape.
    HardwareKeyboard.instance.clearState();
    final handler = KeyEventHandler();
    final operations = <OperationEvent>[];
    handler.operationEventStream.listen(operations.add);

    expect(
      handler.onKeyEvent(
        const KeyRepeatEvent(
          logicalKey: LogicalKeyboardKey.colon,
          physicalKey: PhysicalKeyboardKey.semicolon,
          timeStamp: Duration.zero,
        ),
      ),
      isTrue,
    );
    await pumpEventQueue();

    expect(operations, isEmpty, reason: 'auto-repeat never dispatches');
  });

  test('失焦复位后功能键不会卡住', () async {
    final handler = KeyEventHandler();
    final operations = <OperationEvent>[];
    handler.operationEventStream.listen(operations.add);

    // 按住 F1：第二次 KeyDown 被抑制。
    _keyDown(handler, LogicalKeyboardKey.f1, PhysicalKeyboardKey.f1);
    _keyDown(handler, LogicalKeyboardKey.f1, PhysicalKeyboardKey.f1);
    await pumpEventQueue();
    expect(operations, [OperationEvent.cq]);

    // 窗口失焦时 KeyUp 可能被别的应用吃掉，复位后必须能再次触发。
    handler.resetPressedKeys();
    _keyDown(handler, LogicalKeyboardKey.f1, PhysicalKeyboardKey.f1);
    await pumpEventQueue();
    expect(operations, [OperationEvent.cq, OperationEvent.cq]);
  });

  group('按键消费返回值矩阵', () {
    test('无修饰键 F1-F12（含 Spare）在 Down/Repeat/Up 均返回 true', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      for (final pair in [
        (LogicalKeyboardKey.f5, PhysicalKeyboardKey.f5),
        (LogicalKeyboardKey.f9, PhysicalKeyboardKey.f9), // Spare
      ]) {
        expect(
          handler.onKeyEvent(
            KeyDownEvent(
              logicalKey: pair.$1,
              physicalKey: pair.$2,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
        expect(
          handler.onKeyEvent(
            KeyRepeatEvent(
              logicalKey: pair.$1,
              physicalKey: pair.$2,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
        expect(
          handler.onKeyEvent(
            KeyUpEvent(
              logicalKey: pair.$1,
              physicalKey: pair.$2,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
      }

      await pumpEventQueue();
      expect(operations, [OperationEvent.hisCall]);
    });

    test('暂停态裸 F5 仍返回 true 且不派发；其他键返回 false', () async {
      final handler = KeyEventHandler(isPaused: () => true);
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );
      expect(
        handler.onKeyEvent(
          const KeyRepeatEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );
      expect(
        handler.onKeyEvent(
          const KeyUpEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );

      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.escape,
            physicalKey: PhysicalKeyboardKey.escape,
            timeStamp: Duration.zero,
          ),
        ),
        isFalse,
      );
      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.semicolon,
            physicalKey: PhysicalKeyboardKey.semicolon,
            timeStamp: Duration.zero,
          ),
        ),
        isFalse,
      );

      _holdModifier(LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft);
      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.keyQ,
            physicalKey: PhysicalKeyboardKey.keyQ,
            timeStamp: Duration.zero,
          ),
        ),
        isFalse,
      );

      await pumpEventQueue();
      expect(operations, isEmpty);
    });

    test('带修饰键的 F5 返回 false，且松开时仍解除锁存', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      // 先按裸 F5 置起锁存，再按住 Shift 松开 F5。
      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );
      _holdModifier(
        LogicalKeyboardKey.shiftLeft,
        PhysicalKeyboardKey.shiftLeft,
      );
      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isFalse,
      );
      expect(
        handler.onKeyEvent(
          const KeyRepeatEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isFalse,
      );
      expect(
        handler.onKeyEvent(
          const KeyUpEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isFalse,
      );

      // 释放 Shift 后再次按裸 F5，必须仍可触发（锁存未被卡住）。
      HardwareKeyboard.instance.clearState();
      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.f5,
            physicalKey: PhysicalKeyboardKey.f5,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );
      await pumpEventQueue();
      expect(operations, [OperationEvent.hisCall, OperationEvent.hisCall]);
    });

    test('裸分号 Down/Repeat 与裸回车 Down 返回 true；Space/Esc 与普通字母返回 false', () async {
      final handler = KeyEventHandler();
      final operations = <OperationEvent>[];
      handler.operationEventStream.listen(operations.add);

      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.semicolon,
            physicalKey: PhysicalKeyboardKey.semicolon,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );
      expect(
        handler.onKeyEvent(
          const KeyRepeatEvent(
            logicalKey: LogicalKeyboardKey.semicolon,
            physicalKey: PhysicalKeyboardKey.semicolon,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
      );

      expect(
        handler.onKeyEvent(
          const KeyDownEvent(
            logicalKey: LogicalKeyboardKey.enter,
            physicalKey: PhysicalKeyboardKey.enter,
            timeStamp: Duration.zero,
          ),
        ),
        isTrue,
        reason: 'bare Enter is consumed so it cannot fall back to text input',
      );
      for (final pair in [
        (LogicalKeyboardKey.space, PhysicalKeyboardKey.space),
        (LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape),
        (LogicalKeyboardKey.keyY, PhysicalKeyboardKey.keyY),
        (LogicalKeyboardKey.digit5, PhysicalKeyboardKey.digit5),
      ]) {
        expect(
          handler.onKeyEvent(
            KeyDownEvent(
              logicalKey: pair.$1,
              physicalKey: pair.$2,
              timeStamp: Duration.zero,
            ),
          ),
          isFalse,
          reason: '${pair.$1.debugName} should not be consumed',
        );
      }

      await pumpEventQueue();
      expect(operations, [
        OperationEvent.hisCallAndMyExchange,
        OperationEvent.submit,
        OperationEvent.cancel,
      ]);
    });

    for (final (logical, physical) in const [
      (LogicalKeyboardKey.enter, PhysicalKeyboardKey.enter),
      (LogicalKeyboardKey.numpadEnter, PhysicalKeyboardKey.numpadEnter),
    ]) {
      test('${logical.debugName} Down 派发一次、Repeat 消费不派发、Up 不派发', () async {
        final handler = KeyEventHandler();
        final operations = <OperationEvent>[];
        handler.operationEventStream.listen(operations.add);

        expect(
          handler.onKeyEvent(
            KeyDownEvent(
              logicalKey: logical,
              physicalKey: physical,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
        expect(
          handler.onKeyEvent(
            KeyRepeatEvent(
              logicalKey: logical,
              physicalKey: physical,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
        expect(
          handler.onKeyEvent(
            KeyUpEvent(
              logicalKey: logical,
              physicalKey: physical,
              timeStamp: Duration.zero,
            ),
          ),
          isFalse,
        );
        await pumpEventQueue();
        expect(operations, [OperationEvent.submit]);

        // Two independent presses still dispatch twice.
        expect(
          handler.onKeyEvent(
            KeyDownEvent(
              logicalKey: logical,
              physicalKey: physical,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
        expect(
          handler.onKeyEvent(
            KeyUpEvent(
              logicalKey: logical,
              physicalKey: physical,
              timeStamp: Duration.zero,
            ),
          ),
          isFalse,
        );
        expect(
          handler.onKeyEvent(
            KeyDownEvent(
              logicalKey: logical,
              physicalKey: physical,
              timeStamp: Duration.zero,
            ),
          ),
          isTrue,
        );
        await pumpEventQueue();
        expect(operations, [
          OperationEvent.submit,
          OperationEvent.submit,
          OperationEvent.submit,
        ]);
      });

      test('${logical.debugName} 组合键、暂停和输入法选词期间不消费不派发', () async {
        var paused = false;
        var composing = false;
        final handler = KeyEventHandler(
          isPaused: () => paused,
          isQsoComposing: () => composing,
        );
        final operations = <OperationEvent>[];
        handler.operationEventStream.listen(operations.add);

        KeyEvent down() => KeyDownEvent(
          logicalKey: logical,
          physicalKey: physical,
          timeStamp: Duration.zero,
        );
        KeyEvent repeat() => KeyRepeatEvent(
          logicalKey: logical,
          physicalKey: physical,
          timeStamp: Duration.zero,
        );
        KeyEvent up() => KeyUpEvent(
          logicalKey: logical,
          physicalKey: physical,
          timeStamp: Duration.zero,
        );

        for (final modifier in const [
          (LogicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftLeft),
          (LogicalKeyboardKey.controlLeft, PhysicalKeyboardKey.controlLeft),
          (LogicalKeyboardKey.altLeft, PhysicalKeyboardKey.altLeft),
          (LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft),
        ]) {
          _holdModifier(modifier.$1, modifier.$2);
          expect(handler.onKeyEvent(down()), isFalse);
          expect(handler.onKeyEvent(repeat()), isFalse);
          expect(handler.onKeyEvent(up()), isFalse);
          HardwareKeyboard.instance.clearState();
        }
        await pumpEventQueue();
        expect(operations, isEmpty);

        paused = true;
        expect(handler.onKeyEvent(down()), isFalse);
        expect(handler.onKeyEvent(repeat()), isFalse);
        expect(handler.onKeyEvent(up()), isFalse);
        paused = false;

        composing = true;
        expect(handler.onKeyEvent(down()), isFalse);
        expect(handler.onKeyEvent(repeat()), isFalse);
        expect(handler.onKeyEvent(up()), isFalse);
        await pumpEventQueue();
        expect(operations, isEmpty);

        composing = false;
        expect(handler.onKeyEvent(down()), isTrue);
        expect(handler.onKeyEvent(repeat()), isTrue);
        expect(handler.onKeyEvent(up()), isFalse);
        await pumpEventQueue();
        expect(operations, [OperationEvent.submit]);
      });
    }
  });
}

void _keyDown(
  KeyEventHandler handler,
  LogicalKeyboardKey logicalKey,
  PhysicalKeyboardKey physicalKey,
) {
  handler.onKeyEvent(
    KeyDownEvent(
      logicalKey: logicalKey,
      physicalKey: physicalKey,
      timeStamp: Duration.zero,
    ),
  );
}

void _press(
  KeyEventHandler handler,
  LogicalKeyboardKey logicalKey,
  PhysicalKeyboardKey physicalKey,
) {
  handler
    ..onKeyEvent(
      KeyDownEvent(
        logicalKey: logicalKey,
        physicalKey: physicalKey,
        timeStamp: Duration.zero,
      ),
    )
    ..onKeyEvent(
      KeyUpEvent(
        logicalKey: logicalKey,
        physicalKey: physicalKey,
        timeStamp: Duration.zero,
      ),
    );
}

/// Feeds the framework's own pressed state, which is what the handler reads to
/// tell a shortcut from a modifier combination.
void _holdModifier(
  LogicalKeyboardKey logicalKey,
  PhysicalKeyboardKey physicalKey,
) {
  HardwareKeyboard.instance.handleKeyEvent(
    KeyDownEvent(
      logicalKey: logicalKey,
      physicalKey: physicalKey,
      timeStamp: Duration.zero,
    ),
  );
}
