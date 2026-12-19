import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/input/input_isolation.dart';
import 'package:ssb_runner/platform/input/text_input_focus.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// The two editable slots in the console. Tracked explicitly because on the web
/// [FocusNode.hasFocus] can stay `true` while the browser's hidden text input
/// is gone, so it cannot be used to decide where the next character belongs.
enum QsoFieldSlot { callSign, exchange }

final Set<LogicalKeyboardKey> _functionLogicalKeys = {
  for (final key in FunctionKey.values) key.logicalKey,
};

/// Consumes bare F1–F12 while a QSO field is focused outside an active run.
///
/// During a run `ContestRunningManager` intercepts them first; on standby this
/// keeps an accidental F5 from reaching macOS `NSTextView.complete:`.
KeyEventResult consumeBareFunctionKey(FocusNode node, KeyEvent event) {
  final hasModifier =
      HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isAltPressed ||
      HardwareKeyboard.instance.isMetaPressed;
  if (hasModifier || !_functionLogicalKeys.contains(event.logicalKey)) {
    return KeyEventResult.ignored;
  }
  return KeyEventResult.handled;
}

/// Keeps the browser's text input attached to the console's active field.
///
/// The console state owns the focus nodes and the paused-session lock; this
/// mixin owns the retry choreography that repairs a detached web input.
mixin QsoDomFocus<T extends StatefulWidget> on State<T> {
  /// The field that owns text entry: what Space switches from, and what the
  /// web focus guard repairs when the DOM drifts away.
  QsoFieldSlot activeField = QsoFieldSlot.callSign;

  /// Monotonic ticket for delayed focus requests and DOM repairs.
  int _focusRequest = 0;

  /// Ticket owned by an in-flight `unfocus()` / re-focus cycle.
  int? _reattachRequest;

  /// While the run is paused (including the 3-2-1 resume window), both editable
  /// fields become read-only. This is the single gate for text entry: the
  /// controllers keep their drafts, and nothing reaches the input cubit.
  bool get inputLocked;

  /// The focus node of [slot], owned by the console state.
  FocusNode nodeFor(QsoFieldSlot slot);

  /// Whether the platform text input is attached to the focused field.
  ///
  /// Overridable so a widget test can reproduce a detached input, which native
  /// platforms never report.
  @visibleForTesting
  bool get textInputAttached => isTextInputDomFocused;

  /// Drops any pending frame callback that was scheduled for an earlier focus
  /// target or session phase.
  void invalidatePendingFocus() {
    _focusRequest++;
  }

  /// Drops pending repairs when focus moved to an external widget (a dialog,
  /// button, or another input).
  void handleFieldBlur() {
    if (_reattachRequest == _focusRequest) {
      return;
    }
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null &&
        primaryFocus != nodeFor(QsoFieldSlot.callSign) &&
        primaryFocus != nodeFor(QsoFieldSlot.exchange)) {
      _focusRequest++;
    }
  }

  bool _isFocusRequestCurrent(int request, QsoFieldSlot slot) =>
      mounted && request == _focusRequest && slot == activeField;

  void scheduleDomFocusRepair(String reason) {
    if (reviewInputIsolated) return;
    final request = _focusRequest;
    final target = activeField;
    afterFrame(() {
      if (!isFocusRequestCurrent(request, target)) {
        return;
      }
      _repairDomFocus(reason);
    });
  }

  bool isFocusRequestCurrent(int request, QsoFieldSlot slot) =>
      _isFocusRequestCurrent(request, slot);

  /// Re-attaches the browser's text input when Flutter still owns the focus but
  /// the DOM does not.
  ///
  /// Only drift is repaired: when another widget owns the Flutter focus (a
  /// dialog, a button) the console must not steal it back.
  void _repairDomFocus(String reason) {
    if (!mounted || inputLocked || reviewInputIsolated) {
      return;
    }

    final node = nodeFor(activeField);
    if (!node.hasFocus || textInputAttached) {
      return;
    }

    log.warn(
      'text input lost DOM focus; re-attaching',
      tag: 'input',
      fields: {'field': activeField.name, 'reason': reason},
    );
    _forceReattach(node, reason);
  }

  /// Moves focus after the frame and verifies the browser attached its hidden
  /// input. A `requestFocus()` that only updates the Flutter tree is exactly the
  /// "field looks focused but cannot be typed into" failure, so it is retried
  /// once with a fresh text input connection.
  void focusField(QsoFieldSlot slot, String reason) {
    final request = ++_focusRequest;
    activeField = slot;
    afterFrame(() {
      if (!isFocusRequestCurrent(request, slot)) {
        return;
      }
      final node = nodeFor(slot)..requestFocus();
      _verifyFocusRequest((
        node: node,
        slot: slot,
        request: request,
        reason: reason,
      ));
    });
  }

  /// Switches focus synchronously inside the Space key callback so the key is
  /// consumed and the caret never reaches the old field's platform text input.
  void switchFocusNow(QsoFieldSlot slot, String reason) {
    final request = ++_focusRequest;
    activeField = slot;
    final node = nodeFor(slot)..requestFocus();
    _verifyFocusRequest((
      node: node,
      slot: slot,
      request: request,
      reason: reason,
    ));
  }

  void _verifyFocusRequest(
    ({FocusNode node, QsoFieldSlot slot, int request, String reason}) target,
  ) {
    afterFrame(() {
      if (reviewInputIsolated ||
          !isFocusRequestCurrent(target.request, target.slot) ||
          nodeFor(target.slot) != target.node) {
        return;
      }
      if (!target.node.hasFocus || textInputAttached) {
        return;
      }

      log.warn(
        'text input not attached after focus',
        tag: 'input',
        fields: {'field': target.slot.name, 'reason': target.reason},
      );
      _forceReattach(target.node, target.reason);
    });
  }

  void _forceReattach(FocusNode node, String reason) {
    if (reviewInputIsolated) return;
    final slot = node == nodeFor(QsoFieldSlot.callSign)
        ? QsoFieldSlot.callSign
        : QsoFieldSlot.exchange;
    final request = ++_focusRequest;
    _reattachRequest = request;
    activeField = slot;
    node.unfocus();
    afterFrame(() {
      if (!_canCompleteReattach(node, slot, request)) {
        return;
      }
      node.requestFocus();
      afterFrame(() => _logReattachResult(node, slot, request, reason));
    });
  }

  void _logReattachResult(
    FocusNode node,
    QsoFieldSlot slot,
    int request,
    String reason,
  ) {
    if (_reattachRequest == request) {
      _reattachRequest = null;
    }
    if (!isFocusRequestCurrent(request, slot) || nodeFor(slot) != node) {
      return;
    }
    log.debug(
      'text input reattach result',
      tag: 'input',
      fields: {'attached': textInputAttached, 'reason': reason},
    );
  }

  bool _canCompleteReattach(FocusNode node, QsoFieldSlot slot, int request) {
    if (!isFocusRequestCurrent(request, slot) || nodeFor(slot) != node) {
      _clearReattach(request);
      return false;
    }
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null &&
        primaryFocus != node &&
        primaryFocus is! FocusScopeNode) {
      _clearReattach(request);
      return false;
    }
    return true;
  }

  void _clearReattach(int request) {
    if (_reattachRequest == request) {
      _reattachRequest = null;
    }
  }

  /// Runs [action] after the next frame, and makes sure that frame happens.
  ///
  /// `addPostFrameCallback` alone never schedules a frame: on an idle screen
  /// (for example right after a pause) the focus move would wait forever.
  void afterFrame(void Function() action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      action();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// Whether [value] currently holds an open IME composition range.
bool hasOpenComposition(TextEditingValue value) =>
    value.isComposingRangeValid && !value.composing.isCollapsed;

/// Collapses [controller]'s selection at its existing extent when in bounds,
/// leaving text and any composition range untouched.
void collapseSelectionAtExtent(TextEditingController controller) {
  final value = controller.value;
  final textLength = value.text.length;
  final selection = value.selection;
  final useExtent =
      selection.isValid &&
      selection.extentOffset >= 0 &&
      selection.extentOffset <= textLength;
  final offset = useExtent ? selection.extentOffset : textLength;
  controller.value = value.copyWith(
    selection: TextSelection.collapsed(offset: offset),
  );
}
