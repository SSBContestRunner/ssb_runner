import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/logging/app_logger.dart';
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

  void scheduleDomFocusRepair(String reason) {
    afterFrame(() => _repairDomFocus(reason));
  }

  /// Re-attaches the browser's text input when Flutter still owns the focus but
  /// the DOM does not.
  ///
  /// Only drift is repaired: when another widget owns the Flutter focus (a
  /// dialog, a button) the console must not steal it back.
  void _repairDomFocus(String reason) {
    if (!mounted || inputLocked) {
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
    activeField = slot;
    afterFrame(() {
      final node = nodeFor(slot)..requestFocus();
      afterFrame(() {
        if (!node.hasFocus || textInputAttached) {
          return;
        }

        log.warn(
          'text input not attached after focus',
          tag: 'input',
          fields: {'field': slot.name, 'reason': reason},
        );
        _forceReattach(node, reason);
      });
    });
  }

  void _forceReattach(FocusNode node, String reason) {
    node.unfocus();
    afterFrame(() {
      node.requestFocus();
      afterFrame(() {
        log.debug(
          'text input reattach result',
          tag: 'input',
          fields: {'attached': textInputAttached, 'reason': reason},
        );
      });
    });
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
