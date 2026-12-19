import 'dart:async';

import 'package:flutter/services.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/input/input_isolation.dart';
import 'package:ssb_runner/settings/app_settings.dart';

typedef _KeySpec = ({
  LogicalKeyboardKey key,
  LogicalKeyboardKey? altKey,
  PhysicalKeyboardKey? physicalKey,
});

/// The default F1–F12 bindings, derived from [FunctionKey] so the keys and the
/// settings share one source.
List<FunctionKeyBinding> get _defaultBindings => [
  for (final key in FunctionKey.values)
    FunctionKeyBinding(key, key.defaultAction),
];

class KeyEventHandler {
  new({List<FunctionKeyBinding>? bindings, this.isPaused, this.isQsoComposing})
    : _bindings = bindings ?? _defaultBindings;

  /// Gates every shortcut while the session is paused. Pause and resume are
  /// button-only, and a paused run must not react to Enter/Esc/`;`/F-keys.
  final bool Function()? isPaused;

  /// Synchronous query: true while an IME candidate composition is open in
  /// the focused QSO field. Enter belongs to the input method then.
  final bool Function()? isQsoComposing;

  final List<FunctionKeyBinding> _bindings;

  late final Map<LogicalKeyboardKey, OperationAction?> _actionByKey = {
    for (final binding in _bindings) binding.key.logicalKey: binding.action,
  };

  bool _isFunctionKeyPressed = false;

  /// The paused gate swallows keys without a trace, which is indistinguishable
  /// from a dead keyboard in a bug report. The first swallowed key of a pause
  /// episode is logged once.
  bool _pausedKeyLogged = false;

  final StreamController<OperationEvent> _operationEventController =
      StreamController.broadcast();
  Stream<OperationEvent> get operationEventStream =>
      _operationEventController.stream;

  /// Any modifier held counts as a combination, not as the shortcut itself.
  ///
  /// This is read from [HardwareKeyboard] rather than tracked here: the
  /// framework updates its pressed state before calling the handlers, so it
  /// cannot go stale if a key-up is missed (e.g. released while the window was
  /// inactive), which used to disable `;`, Enter, Esc and Space silently.
  /// Any modifier turns a function key into someone else's shortcut, so the
  /// F1–F12 branch stays silent while Shift, Ctrl, Alt or Meta is held and only
  /// a bare function key dispatches. Fixed shortcuts keep their own rules
  /// below; in particular `;` still accepts Shift.
  bool get _hasModifierPressed =>
      HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isAltPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  /// Modifier names for the key log, so a "dead" `;` can be diagnosed from the
  /// file without reproducing it.
  String get _modifierLabel => [
    if (HardwareKeyboard.instance.isMetaPressed) 'meta',
    if (HardwareKeyboard.instance.isControlPressed) 'control',
    if (HardwareKeyboard.instance.isAltPressed) 'alt',
    if (HardwareKeyboard.instance.isShiftPressed) 'shift',
  ].join('+');

  bool _isBareFunctionKey(LogicalKeyboardKey key) =>
      !_hasModifierPressed && _actionByKey.containsKey(key);

  bool _matchesSemicolon(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.semicolon ||
      event.physicalKey == PhysicalKeyboardKey.semicolon;

  bool _matchesEnter(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.enter ||
      event.logicalKey == LogicalKeyboardKey.numpadEnter;

  bool _isImeComposing() => isQsoComposing?.call() ?? false;

  /// Handles [event] and returns whether the shortcut was consumed.
  ///
  /// Returning `true` tells Flutter's keyboard manager not to fall back to the
  /// platform text input plugin. On macOS `FlutterTextInputPlugin` subclasses
  /// `NSTextView`, where an unhandled bare `F5` maps to `complete:` and enters
  /// a modal AppKit tracking loop whenever `NSSpellChecker` finds completions.
  bool onKeyEvent(KeyEvent event) {
    if (reviewInputIsolated) {
      return false;
    }
    if (event is KeyDownEvent) {
      return _handleKeyPressed(event);
    }
    if (event is KeyRepeatEvent) {
      return _handleKeyRepeated(event);
    }
    if (event is KeyUpEvent) {
      return _handleFunctionKeyReleased(event.logicalKey);
    }
    return false;
  }

  /// A repeat only reports consumption: it never dispatches a shortcut.
  bool _handleKeyRepeated(KeyRepeatEvent event) {
    if (_isBareFunctionKey(event.logicalKey)) {
      return true;
    }
    if (!(isPaused?.call() ?? false) && !_hasModifierPressed) {
      if (_matchesEnter(event) && !_isImeComposing()) {
        return true;
      }
      if (_matchesSemicolon(event)) {
        return true;
      }
    }
    return false;
  }

  /// Drops the "a function key is still held" latch.
  ///
  /// Called when the window stops being active: the key-up can be delivered
  /// somewhere else, and a stuck latch would make every F-key dead until one is
  /// pressed and released again in this window.
  void resetPressedKeys() {
    _isFunctionKeyPressed = false;
  }

  /// [KeyRepeatEvent] is deliberately not dispatched: holding a shortcut down
  /// sends a key once, and auto-repeat must not storm the state machine.
  bool _handleKeyPressed(KeyEvent event) {
    final key = event.logicalKey;

    // Swallow the key entirely rather than letting it fall through: an event
    // that reaches the manager could still surface as an ignored shortcut.
    // Bare function keys are still reported as consumed so macOS does not open
    // `NSTextView.complete:` on F5 while the run is paused.
    if (isPaused?.call() ?? false) {
      return _swallowPausedKey(key);
    }
    _pausedKeyLogged = false;

    var consumed = _dispatchFunctionKey(key);
    if (_dispatchFixedShortcuts(event)) {
      consumed = true;
    }
    return consumed;
  }

  bool _swallowPausedKey(LogicalKeyboardKey key) {
    if (!_pausedKeyLogged) {
      _pausedKeyLogged = true;
      log.info(
        'key swallowed: run is paused',
        tag: 'key',
        fields: {'key': key.debugName},
      );
    }
    return _isBareFunctionKey(key);
  }

  bool _dispatchFunctionKey(LogicalKeyboardKey key) {
    if (!_actionByKey.containsKey(key)) {
      return false;
    }
    if (_hasModifierPressed) {
      log.debug(
        'function key ignored: modifier held',
        tag: 'key',
        fields: {'key': key.debugName, 'modifiers': _modifierLabel},
      );
      return false;
    }
    _handleFunctionKeyPressed(key);
    return true;
  }

  bool _dispatchFixedShortcuts(KeyEvent event) {
    var consumed = false;
    if (_checkSingleKeyPressed(
      event,
      (
        key: LogicalKeyboardKey.enter,
        altKey: LogicalKeyboardKey.numpadEnter,
        physicalKey: null,
      ),
      () => _operationEventController.add(OperationEvent.submit),
      canActivate: () => !_isImeComposing(),
    )) {
      consumed = true;
    }

    _checkSingleKeyPressed(event, (
      key: LogicalKeyboardKey.escape,
      altKey: null,
      physicalKey: null,
    ), () => _operationEventController.add(OperationEvent.cancel));

    // Only a bare `;` counts. The physical key is still accepted so a layout
    // that reports `:` for the same key keeps working, but Shift is treated as
    // a modifier like everywhere else and suppresses the shortcut.
    if (_checkSingleKeyPressed(
      event,
      (
        key: LogicalKeyboardKey.semicolon,
        altKey: null,
        physicalKey: PhysicalKeyboardKey.semicolon,
      ),
      () => _operationEventController.add(OperationEvent.hisCallAndMyExchange),
    )) {
      consumed = true;
    }
    return consumed;
  }

  bool _matchesKeySpec(KeyEvent event, _KeySpec spec) {
    if (event.logicalKey == spec.key) {
      return true;
    }
    if (spec.altKey != null && event.logicalKey == spec.altKey) {
      return true;
    }
    return spec.physicalKey != null && event.physicalKey == spec.physicalKey;
  }

  bool _checkSingleKeyPressed(
    KeyEvent event,
    _KeySpec spec,
    void Function() block, {
    bool Function()? canActivate,
  }) {
    if (!_matchesKeySpec(event, spec)) {
      return false;
    }

    if (_hasModifierPressed) {
      log.debug(
        'shortcut ignored: modifier held',
        tag: 'key',
        fields: {'key': spec.key.debugName, 'modifiers': _modifierLabel},
      );
      return false;
    }

    if (canActivate != null && !canActivate()) {
      log.debug(
        'shortcut ignored: input method composing',
        tag: 'key',
        fields: {'key': spec.key.debugName, 'modifiers': _modifierLabel},
      );
      return false;
    }

    log.debug(
      'shortcut',
      tag: 'key',
      fields: {'key': spec.key.debugName, 'modifiers': _modifierLabel},
    );
    block();
    return true;
  }

  void _handleFunctionKeyPressed(LogicalKeyboardKey key) {
    if (_isFunctionKeyPressed) {
      return;
    }

    _isFunctionKeyPressed = true;

    // Spare keys are recognised as function keys but dispatch nothing.
    final action = _actionByKey[key];
    log.debug(
      'function key',
      tag: 'key',
      fields: {
        'key': key.debugName,
        'action': action?.name ?? 'spare',
        'consumed': true,
      },
    );
    if (action != null) {
      _operationEventController.add(operationEventFor(action));
    }
  }

  bool _handleFunctionKeyReleased(LogicalKeyboardKey key) {
    if (!_actionByKey.containsKey(key)) {
      return false;
    }
    _isFunctionKeyPressed = false;
    return !_hasModifierPressed;
  }
}

List<FunctionKeyBinding> functionKeysFromSettings(AppSettings settings) =>
    settings.functionKeyBindings;

/// Shortcut event produced by [action].
///
/// A table instead of a switch keeps the mapping in one readable place and
/// leaves the enum free to grow without widening any function.
OperationEvent operationEventFor(OperationAction action) =>
    _eventByAction[action]!;

const Map<OperationAction, OperationEvent> _eventByAction = {
  OperationAction.cq: OperationEvent.cq,
  OperationAction.exchange: OperationEvent.exch,
  OperationAction.tu: OperationEvent.tu,
  OperationAction.myCall: OperationEvent.myCall,
  OperationAction.hisCall: OperationEvent.hisCall,
  OperationAction.before: OperationEvent.b4,
  OperationAction.again: OperationEvent.agn,
  OperationAction.noCopy: OperationEvent.nil,
  OperationAction.wipe: OperationEvent.wipe,
};

enum OperationEvent {
  cq(btnText: 'CQ'),
  exch(btnText: 'EXCH'),
  tu(btnText: 'TU'),
  myCall(btnText: '<my>'),
  hisCall(btnText: '<his>'),
  b4(btnText: 'B4'),
  agn(btnText: 'AGN'),
  nil(btnText: 'NIL'),
  wipe(btnText: 'Wipe'),
  submit(btnText: ''),
  cancel(btnText: ''),
  hisCallAndMyExchange(btnText: '');

  new({required this.btnText});

  final String btnText;
}
