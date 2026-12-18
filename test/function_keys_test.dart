import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/settings/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('fresh install uses the N1MM-aligned default table', () async {
    final harness = await _createHarness();
    final bindings = harness.settings.functionKeyBindings;

    expect(bindings, hasLength(12));
    expect(bindings.map((binding) => binding.key), FunctionKey.values);

    expect(bindings[0].action, OperationAction.cq);
    expect(bindings[1].action, OperationAction.exchange);
    expect(bindings[2].action, OperationAction.tu);
    expect(bindings[3].action, OperationAction.myCall);
    expect(bindings[4].action, OperationAction.hisCall);
    expect(bindings[5].action, OperationAction.before);
    expect(bindings[6].action, OperationAction.again);
    expect(bindings[7].action, OperationAction.noCopy);
    expect(bindings[8].action, isNull);
    expect(bindings[9].action, isNull);
    expect(bindings[10].action, isNull);
    expect(bindings[11].action, OperationAction.wipe);
  });

  test('all keys can be Spare without falling back to the defaults', () async {
    final harness = await _createHarness();

    await harness.settings.setFunctionKeyBindings([
      for (final key in FunctionKey.values) FunctionKeyBinding(key, null),
    ]);

    final bindings = harness.settings.functionKeyBindings;
    expect(bindings, hasLength(12));
    expect(bindings.every((binding) => binding.isSpare), isTrue);
  });

  test(
    'partial new settings fill the missing keys from the defaults',
    () async {
      final harness = await _createHarness();
      await harness.prefs.setString('setting_function_key_F12', 'spare');

      final bindings = harness.settings.functionKeyBindings;
      expect(bindings[0].action, OperationAction.cq);
      expect(bindings[8].action, isNull);
      expect(bindings[11].action, isNull);
    },
  );

  test(
    'legacy action bindings migrate on top of the new default table',
    () async {
      final harness = await _createHarness();
      await harness.prefs.setString('setting_key_binding_cq', 'F2');
      await harness.prefs.setString('setting_key_binding_exchange', 'F1');

      final bindings = harness.settings.functionKeyBindings;

      // The operator's swap wins; untouched actions keep their new defaults.
      expect(bindings[0].key, FunctionKey.f1);
      expect(bindings[0].action, OperationAction.exchange);
      expect(bindings[1].key, FunctionKey.f2);
      expect(bindings[1].action, OperationAction.cq);
      expect(bindings[2].action, OperationAction.tu);
      expect(bindings[11].action, OperationAction.wipe);

      // Migration is persisted once, so a later read must not recompute it.
      expect(
        harness.prefs.getString('setting_function_key_F1'),
        OperationAction.exchange.id,
      );
      expect(
        harness.prefs.getString('setting_function_key_F12'),
        OperationAction.wipe.id,
      );
      // Every new key is written, and the old settings stay for rollback.
      for (final key in FunctionKey.values) {
        expect(
          harness.prefs.getString('setting_function_key_${key.label}'),
          isNotNull,
        );
      }
      expect(harness.prefs.getString('setting_key_binding_cq'), 'F2');
      expect(harness.prefs.getString('setting_key_binding_exchange'), 'F1');

      // Re-reading must not re-migrate on top of the written settings.
      final reread = harness.settings.functionKeyBindings;
      expect(reread[0].action, OperationAction.exchange);
      expect(reread[1].action, OperationAction.cq);
      expect(
        harness.prefs.getString('setting_function_key_F1'),
        OperationAction.exchange.id,
      );
    },
  );

  test('dirty legacy conflict keeps customisation and spares the loser', () async {
    final harness = await _createHarness();
    // Both actions claim F2: the later action wins, the earlier becomes Spare.
    await harness.prefs.setString('setting_key_binding_cq', 'F2');
    await harness.prefs.setString('setting_key_binding_exchange', 'F2');

    final bindings = harness.settings.functionKeyBindings;
    expect(bindings[0].isSpare, isTrue);
    expect(bindings[1].action, OperationAction.exchange);
    expect(
      bindings.where((binding) => binding.action == OperationAction.cq),
      isEmpty,
    );

    final assigned = bindings
        .where((binding) => !binding.isSpare)
        .map((binding) => binding.action)
        .toList();
    expect(assigned.toSet(), hasLength(assigned.length));
  });

  test('all F1-F12 keys are recognised, Spare keys stay silent', () async {
    final handler = KeyEventHandler();
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    for (final key in FunctionKey.values) {
      await _press(handler, key.logicalKey, _physicalFunctionKeys[key.index]);
    }

    expect(events, [
      OperationEvent.cq,
      OperationEvent.exch,
      OperationEvent.tu,
      OperationEvent.myCall,
      OperationEvent.hisCall,
      OperationEvent.b4,
      OperationEvent.agn,
      OperationEvent.nil,
      // F9–F11 are Spare: no event.
      OperationEvent.wipe,
    ]);
  });

  test('F12 emits Wipe while Spare keys emit nothing', () async {
    final handler = KeyEventHandler();
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    await _press(handler, LogicalKeyboardKey.f12, PhysicalKeyboardKey.f12);
    expect(events, [OperationEvent.wipe]);

    await _press(handler, LogicalKeyboardKey.f9, PhysicalKeyboardKey.f9);
    expect(events, [OperationEvent.wipe]);

    await _press(handler, LogicalKeyboardKey.f1, PhysicalKeyboardKey.f1);
    expect(events, [OperationEvent.wipe, OperationEvent.cq]);
  });

  test('a held function key fires once until it is released', () async {
    final handler = KeyEventHandler();
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    handler
      ..onKeyEvent(
        const KeyDownEvent(
          logicalKey: LogicalKeyboardKey.f12,
          physicalKey: PhysicalKeyboardKey.f12,
          timeStamp: Duration.zero,
        ),
      )
      ..onKeyEvent(
        const KeyDownEvent(
          logicalKey: LogicalKeyboardKey.f12,
          physicalKey: PhysicalKeyboardKey.f12,
          timeStamp: Duration.zero,
        ),
      );
    await pumpEventQueue();
    expect(events, [OperationEvent.wipe]);

    handler.onKeyEvent(
      const KeyUpEvent(
        logicalKey: LogicalKeyboardKey.f12,
        physicalKey: PhysicalKeyboardKey.f12,
        timeStamp: Duration.zero,
      ),
    );
    await _press(handler, LogicalKeyboardKey.f12, PhysicalKeyboardKey.f12);
    expect(events, [OperationEvent.wipe, OperationEvent.wipe]);
  });

  testWidgets('F12 is handled globally while a text field has focus', (
    tester,
  ) async {
    final handler = KeyEventHandler();
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    bool onKeyEvent(KeyEvent event) => handler.onKeyEvent(event);

    ServicesBinding.instance.keyboard.addHandler(onKeyEvent);
    addTearDown(
      () => ServicesBinding.instance.keyboard.removeHandler(onKeyEvent),
    );

    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(child: TextField(focusNode: focusNode)),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.f12);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f12);
    // Widget tests run in fake async, so pump instead of pumpEventQueue().
    await tester.pump();

    expect(events, [OperationEvent.wipe]);
    expect(focusNode.hasFocus, isTrue);
  });

  test('custom bindings are honoured by the keyboard handler', () async {
    final harness = await _createHarness();
    await harness.settings.setFunctionKeyBindings([
      for (final key in FunctionKey.values)
        FunctionKeyBinding(
          key,
          key == FunctionKey.f9 ? OperationAction.cq : null,
        ),
    ]);

    final handler = KeyEventHandler(
      bindings: functionKeysFromSettings(harness.settings),
    );
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    await _press(handler, LogicalKeyboardKey.f9, PhysicalKeyboardKey.f9);
    expect(events, [OperationEvent.cq]);

    await _press(handler, LogicalKeyboardKey.f1, PhysicalKeyboardKey.f1);
    expect(events, [OperationEvent.cq]);
  });

  test(
    'a duplicate stored action keeps the lowest F key and spares the rest',
    () async {
      final harness = await _createHarness();
      await harness.prefs.setString('setting_function_key_F1', 'exchange');
      await harness.prefs.setString('setting_function_key_F2', 'exchange');
      await harness.prefs.setString('setting_function_key_F5', 'exchange');

      final bindings = harness.settings.functionKeyBindings;

      expect(bindings[0].action, OperationAction.exchange);
      expect(bindings[1].isSpare, isTrue);
      expect(bindings[4].isSpare, isTrue);

      // The repair is persisted, so a later launch starts clean.
      expect(harness.prefs.getString('setting_function_key_F2'), 'spare');
      expect(harness.prefs.getString('setting_function_key_F5'), 'spare');
      expect(harness.settings.functionKeyRepairNoticePending, isTrue);
    },
  );

  test('an unknown stored action id becomes Spare, not the default', () async {
    final harness = await _createHarness();
    await harness.prefs.setString('setting_function_key_F1', 'not-an-action');

    final bindings = harness.settings.functionKeyBindings;

    expect(bindings[0].isSpare, isTrue);
    expect(harness.prefs.getString('setting_function_key_F1'), 'spare');
    expect(harness.settings.functionKeyRepairNoticePending, isTrue);
  });

  test('a duplicated table is rejected and leaves storage untouched', () async {
    final harness = await _createHarness();
    final before = harness.settings.functionKeyBindings;

    final accepted = await harness.settings.setFunctionKeyBindings([
      for (final key in FunctionKey.values)
        FunctionKeyBinding(key, switch (key) {
          FunctionKey.f1 => OperationAction.cq,
          FunctionKey.f2 => OperationAction.cq,
          _ => null,
        }),
    ]);

    expect(accepted, isFalse);
    expect(harness.settings.functionKeysRevision.value, 0);
    expect(
      harness.settings.functionKeyBindings.map((binding) => binding.action),
      before.map((binding) => binding.action),
    );
    expect(harness.prefs.getString('setting_function_key_F2'), 'exchange');
  });

  test('an incomplete table is rejected', () async {
    final harness = await _createHarness();

    final accepted = await harness.settings.setFunctionKeyBindings([
      for (final key in FunctionKey.values.take(11))
        FunctionKeyBinding(key, null),
    ]);

    expect(accepted, isFalse);
    expect(harness.settings.functionKeysRevision.value, 0);
  });

  test('the repair notice is consumed exactly once', () async {
    final harness = await _createHarness();
    await harness.prefs.setString('setting_function_key_F1', 'exchange');
    await harness.prefs.setString('setting_function_key_F2', 'exchange');

    expect(harness.settings.functionKeyBindings[1].isSpare, isTrue);
    expect(harness.settings.takeFunctionKeyRepairNotice(), isTrue);
    expect(harness.settings.takeFunctionKeyRepairNotice(), isFalse);
    expect(harness.settings.functionKeyRepairNoticePending, isFalse);

    // A fresh instance sees the persisted repair and announces nothing.
    final restarted = AppSettings(prefs: harness.prefs);
    expect(restarted.functionKeyBindings[1].isSpare, isTrue);
    expect(restarted.functionKeyRepairNoticePending, isFalse);
  });

  testWidgets('Shift, Ctrl, Alt and Meta keep function keys silent', (
    tester,
  ) async {
    final handler = KeyEventHandler();
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    bool onKeyEvent(KeyEvent event) => handler.onKeyEvent(event);

    ServicesBinding.instance.keyboard.addHandler(onKeyEvent);
    addTearDown(
      () => ServicesBinding.instance.keyboard.removeHandler(onKeyEvent),
    );

    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(child: TextField(focusNode: focusNode)),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();

    for (final modifier in [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.f12);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.f12);
      await tester.sendKeyUpEvent(modifier);
    }
    await tester.pump();
    expect(events, isEmpty);

    // Releasing the modifiers must make the next press work again.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f12);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f12);
    await tester.pump();
    expect(events, [OperationEvent.wipe]);
  });

  testWidgets('Shift + semicolon stays silent, a bare semicolon still works', (
    tester,
  ) async {
    final handler = KeyEventHandler();
    final events = <OperationEvent>[];
    handler.operationEventStream.listen(events.add);

    bool onKeyEvent(KeyEvent event) => handler.onKeyEvent(event);

    ServicesBinding.instance.keyboard.addHandler(onKeyEvent);
    addTearDown(
      () => ServicesBinding.instance.keyboard.removeHandler(onKeyEvent),
    );

    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(child: TextField(focusNode: focusNode)),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.semicolon);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.semicolon);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(events, isEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.semicolon);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.semicolon);
    await tester.pump();
    expect(events, [OperationEvent.hisCallAndMyExchange]);
  });

  testWidgets(
    'F5 is marked handled on the global keyboard hook while focused',
    (tester) async {
      final handler = KeyEventHandler();
      final events = <OperationEvent>[];
      handler.operationEventStream.listen(events.add);

      bool onKeyEvent(KeyEvent event) => handler.onKeyEvent(event);

      ServicesBinding.instance.keyboard.addHandler(onKeyEvent);
      addTearDown(
        () => ServicesBinding.instance.keyboard.removeHandler(onKeyEvent),
      );

      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(child: TextField(focusNode: focusNode)),
        ),
      );
      focusNode.requestFocus();
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      final downHandled = await tester.sendKeyDownEvent(LogicalKeyboardKey.f5);
      final repeatHandled = await tester.sendKeyRepeatEvent(
        LogicalKeyboardKey.f5,
      );
      final upHandled = await tester.sendKeyUpEvent(LogicalKeyboardKey.f5);
      await tester.pump();

      expect(downHandled, isTrue);
      expect(repeatHandled, isTrue);
      expect(upHandled, isTrue);
      expect(events, [OperationEvent.hisCall]);
      expect(focusNode.hasFocus, isTrue);
    },
  );

  test(
    'legacy migration ignores unknown key labels while keeping valid keys',
    () async {
      final harness = await _createHarness();
      await harness.prefs.setString('setting_key_binding_cq', 'UNKNOWN');
      await harness.prefs.setString('setting_key_binding_tu', 'F10');

      final bindings = harness.settings.functionKeyBindings;

      expect(bindings[FunctionKey.f10.index].action, OperationAction.tu);
      expect(bindings[FunctionKey.f1.index].action, OperationAction.cq);
    },
  );
}

Future<void> _press(
  KeyEventHandler handler,
  LogicalKeyboardKey logicalKey,
  PhysicalKeyboardKey physicalKey,
) async {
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
  await pumpEventQueue();
}

const List<PhysicalKeyboardKey> _physicalFunctionKeys = [
  PhysicalKeyboardKey.f1,
  PhysicalKeyboardKey.f2,
  PhysicalKeyboardKey.f3,
  PhysicalKeyboardKey.f4,
  PhysicalKeyboardKey.f5,
  PhysicalKeyboardKey.f6,
  PhysicalKeyboardKey.f7,
  PhysicalKeyboardKey.f8,
  PhysicalKeyboardKey.f9,
  PhysicalKeyboardKey.f10,
  PhysicalKeyboardKey.f11,
  PhysicalKeyboardKey.f12,
];

Future<({AppSettings settings, SharedPreferencesWithCache prefs})>
_createHarness() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return (settings: AppSettings(prefs: prefs), prefs: prefs);
}
