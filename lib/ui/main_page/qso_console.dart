import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/input/text_input_focus.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';
import 'package:ssb_runner/state/qso_log_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/key_reference_launcher.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

class QsoConsole extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(qsoConsoleStateProvider);
    final showHint = snapshot.isRunning && snapshot.showPhaseHint;
    final scheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHint) ...[const _PhaseHintBar(), const SizedBox(height: 8)],
          const _QsoInputArea(fieldHeight: 64),
          const SizedBox(height: 12),
          ExcludeFocus(
            child: _ActionRow(
              onOperationEvent: (event) {
                ref
                    .read(qsoConsoleStateProvider.notifier)
                    .handleOperationEvent(event);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Beginner-only hint: shows what the round is waiting for and which action
/// moves it on, so a mid-QSO phase (e.g. "he wants his serial") is never a
/// silent dead end. Higher difficulties keep this out of the UI; the transition
/// logging still records the same phase changes.
class _PhaseHintBar extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(qsoConsoleStateProvider).state;

    return Row(
      spacing: 8,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: scheme.tertiaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.mic_none_outlined,
            size: 16,
            color: scheme.onTertiaryContainer,
          ),
        ),
        Expanded(
          child: Text(
            _phaseHint(l10n, state),
            key: const Key('phase-hint'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurface),
          ),
        ),
        if (_canAbandon(state))
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: Theme.of(context).textTheme.bodySmall,
            ),
            onPressed: () {
              // Same action as F1: skips the current question (F7 / AGN is
              // what replays it).
              ref
                  .read(qsoConsoleStateProvider.notifier)
                  .handleOperationEvent(OperationEvent.cq);
            },
            child: Text(l10n.abandonRound),
          ),
      ],
    );
  }
}

String _phaseHint(AppLocalizations l10n, SingleCallRunState? state) {
  return switch (state) {
    null => '',
    WaitingCallCopy() => l10n.phaseHintListening,
    HeRepeatingCall() => l10n.phaseHintCallNotCopied,
    HeAskingMyExchange() => l10n.phaseHintHeWantsSerial,
    WaitingHisExchange() => l10n.phaseHintReportSent,
    SendingMyReport() => l10n.phaseHintSendingReport,
    SigningOff() => l10n.phaseHintQsoComplete,
    SpListeningCq() => l10n.phaseHintSpListening,
    SpWaitingHisExchange() => l10n.phaseHintSpHeAnswered,
    SpSigningOff() => l10n.phaseHintSpSigningOff,
  };
}

bool _canAbandon(SingleCallRunState? state) {
  return switch (state) {
    // F1 in `WaitingCallCopy` now skips the whole question (F7 owns the
    // replay), so the hint button stays available while listening too.
    WaitingCallCopy() ||
    HeRepeatingCall() ||
    HeAskingMyExchange() ||
    WaitingHisExchange() ||
    SendingMyReport() => true,
    _ => false,
  };
}

class _QsoInputArea extends ConsumerStatefulWidget {
  const new({required this.fieldHeight});

  final double fieldHeight;

  @override
  ConsumerState<_QsoInputArea> createState() {
    return _QsoInputAreaState();
  }
}

/// The two editable slots in the console. Tracked explicitly because on the web
/// [FocusNode.hasFocus] can stay `true` while the browser's hidden text input
/// is gone, so it cannot be used to decide where the next character belongs.
enum _QsoFieldSlot { callSign, exchange }

final Set<LogicalKeyboardKey> _functionLogicalKeys = {
  for (final key in FunctionKey.values) key.logicalKey,
};

/// Consumes bare F1–F12 while a QSO field is focused outside an active run.
///
/// During a run `ContestRunningManager` intercepts them first; on standby this
/// keeps an accidental F5 from reaching macOS `NSTextView.complete:`.
KeyEventResult _consumeBareFunctionKey(FocusNode _, KeyEvent event) {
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

class _QsoInputAreaState extends ConsumerState<_QsoInputArea> {
  new() {
    _inputControlMap = {fillRst: _fillRst, clearInput: _clearInput};
  }

  late final FocusNode _exchangeFocusNode = FocusNode(
    debugLabel: 'exchangeField',
    onKeyEvent: _onQsoFieldKey,
  );
  late final FocusNode _callSignFocusNode = FocusNode(
    debugLabel: 'callSignField',
    onKeyEvent: _onQsoFieldKey,
  );

  final _callSignEditorController = TextEditingController();
  // RST is always 59 in this app; it is shown greyed out instead of being
  // filled in by F2.
  final _rstEditorController = TextEditingController(text: '59');
  final _exchangeEditorController = TextEditingController();

  late final Map<int, void Function()> _inputControlMap;

  /// Deregisters this state's web DOM focus watch. It is bound to the exact
  /// callback installed below so a state disposed in the same frame cannot
  /// tear down the watch a newly mounted state just installed.
  late final void Function() _removeTextInputFocusWatch;

  /// Deregisters this state's IME composition query, with the same identity
  /// check as the DOM focus watch.
  late final void Function() _removeQsoComposingQuery;

  /// Monotonic ticket for delayed focus requests and DOM repairs. A newer
  /// request, a pause/end, dispose or the operator focusing another control
  /// makes every older frame callback a no-op, so a stale frame cannot steal
  /// focus back from the control the operator just chose.
  int _focusRequest = 0;

  /// The ticket owned by an in-flight [FocusNode.unfocus] / re-focus cycle.
  /// While it matches [_focusRequest], the blur came from our own repair and
  /// must not invalidate that repair.
  int? _reattachRequest;

  /// The field that owns text entry: what Space switches from, and what the
  /// web focus guard repairs when the DOM drifts away.
  _QsoFieldSlot _activeField = _QsoFieldSlot.callSign;

  /// While the run is paused (including the 3-2-1 resume window), both editable
  /// fields become read-only. This is the single gate for text entry: the
  /// controllers keep their drafts, and nothing reaches the input cubit.
  bool _inputLocked = false;

  static bool _locksInput(ContestSessionPhase phase) =>
      phase == ContestSessionPhase.paused ||
      phase == ContestSessionPhase.resuming;

  @override
  void initState() {
    super.initState();
    _inputLocked = _locksInput(ref.read(sessionPhaseProvider));
    _callSignFocusNode.addListener(
      () => _onFocusChanged(_QsoFieldSlot.callSign),
    );
    _exchangeFocusNode.addListener(
      () => _onFocusChanged(_QsoFieldSlot.exchange),
    );
    // Subscribing is a lifecycle side effect: doing it inside build() would
    // re-run it on every rebuild once the first attempt throws.
    _attachInputControl();
    _removeTextInputFocusWatch = installTextInputFocusWatch(
      () => _scheduleDomFocusRepair('window'),
    );
    _removeQsoComposingQuery = ref
        .read(contestInputHandlerProvider)
        .registerQsoComposingQuery(_isQsoComposing);
  }

  void _attachInputControl() {
    ref.read(qsoInputControlProvider.notifier).callback = (inputControl) {
      _inputControlMap[inputControl]?.call();
    };
  }

  void _fillRst() {
    // RST is fixed at 59, so F2 only moves the caret to the received exchange.
    _focusField(_QsoFieldSlot.exchange, 'fillRst');
  }

  void _clearInput() {
    _callSignEditorController.clear();
    _exchangeEditorController.clear();

    _focusField(_QsoFieldSlot.callSign, 'clear');
  }

  FocusNode _nodeFor(_QsoFieldSlot slot) =>
      slot == _QsoFieldSlot.callSign ? _callSignFocusNode : _exchangeFocusNode;

  TextEditingController _controllerFor(_QsoFieldSlot slot) =>
      slot == _QsoFieldSlot.callSign
      ? _callSignEditorController
      : _exchangeEditorController;

  bool _hasOpenComposition(TextEditingValue value) =>
      value.isComposingRangeValid && !value.composing.isCollapsed;

  /// Read-only synchronous query used by the Enter shortcut gate: while an IME
  /// candidate list is open in the focused QSO field, Space and Enter belong
  /// to the input method rather than to the console or the state machine.
  bool _isQsoComposing() {
    if (!mounted) {
      return false;
    }
    if (_callSignFocusNode.hasPrimaryFocus) {
      return _hasOpenComposition(_callSignEditorController.value);
    }
    if (_exchangeFocusNode.hasPrimaryFocus) {
      return _hasOpenComposition(_exchangeEditorController.value);
    }
    return false;
  }

  /// Keeps the focused field's own Space handling local to the field instead
  /// of racing a global keyboard listener from the previous frame.
  KeyEventResult _onQsoFieldKey(FocusNode node, KeyEvent event) {
    final functionResult = _consumeBareFunctionKey(node, event);
    if (functionResult == KeyEventResult.handled) {
      return functionResult;
    }
    if (event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    if (!node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    if (ref.read(sessionPhaseProvider) != ContestSessionPhase.running ||
        _inputLocked) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final source = node == _callSignFocusNode
        ? _QsoFieldSlot.callSign
        : _QsoFieldSlot.exchange;
    if (_hasOpenComposition(_controllerFor(source).value)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent) {
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) {
      final target = source == _QsoFieldSlot.callSign
          ? _QsoFieldSlot.exchange
          : _QsoFieldSlot.callSign;
      _collapseTargetSelection(target);
      _switchFocusNow(target, 'space');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Collapses the target's caret at its existing extent when that extent is
  /// still inside the text; otherwise places it at the end. Only the selection
  /// changes: the text and any composition range are left untouched.
  void _collapseTargetSelection(_QsoFieldSlot target) {
    final controller = _controllerFor(target);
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

  void _onFocusChanged(_QsoFieldSlot slot) {
    if (!mounted) {
      return;
    }

    final node = _nodeFor(slot);
    if (node.hasFocus) {
      if (_activeField != slot) {
        // The operator focused the other field directly; abandon any delayed
        // request aimed at the previous target.
        _activeField = slot;
        _focusRequest++;
      }
    } else {
      _uppercaseOnBlur(slot);
      if (_reattachRequest != _focusRequest) {
        final primaryFocus = FocusManager.instance.primaryFocus;
        if (primaryFocus != null &&
            primaryFocus != _callSignFocusNode &&
            primaryFocus != _exchangeFocusNode) {
          // Focus really moved to another control (button, dialog, another
          // input). Our own unfocus() is covered by [_reattachRequest].
          _focusRequest++;
        }
      }
    }
    log.debug(
      'focus changed',
      tag: 'input',
      fields: {
        'field': slot.name,
        'hasFocus': node.hasFocus,
        'hasPrimaryFocus': node.hasPrimaryFocus,
        'domTextInputFocused': isTextInputDomFocused,
      },
    );
  }

  /// Commits a value the IME left lowercase or still composing when the field
  /// lost focus. A paused session keeps its drafts untouched.
  void _uppercaseOnBlur(_QsoFieldSlot slot) {
    if (_inputLocked) {
      return;
    }

    final isCallSign = slot == _QsoFieldSlot.callSign;
    final normalized = uppercaseFieldOnBlur(
      isCallSign ? _callSignEditorController : _exchangeEditorController,
    );
    if (normalized == null) {
      return;
    }

    if (isCallSign) {
      _onCallChanged(normalized);
    } else {
      _onExchangeChanged(normalized);
    }
  }

  void _onCallChanged(String value) {
    log.debug(
      'text edited',
      tag: 'input',
      fields: {'field': 'callSign', 'length': value.length},
    );
    ref.read(qsoConsoleStateProvider.notifier).onCallInput(value);
  }

  void _onExchangeChanged(String value) {
    log.debug(
      'text edited',
      tag: 'input',
      fields: {'field': 'exchange', 'length': value.length},
    );
    ref.read(qsoConsoleStateProvider.notifier).onExchangeInput(value);
  }

  /// Runs [action] after the next frame, and makes sure that frame happens.
  ///
  /// `addPostFrameCallback` alone never schedules a frame: on an idle screen
  /// (for example right after a pause) the focus move would wait forever.
  void _afterFrame(void Function() action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      action();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleDomFocusRepair(String reason) {
    final request = _focusRequest;
    final target = _activeField;
    _afterFrame(() {
      if (!mounted || request != _focusRequest || target != _activeField) {
        return;
      }
      _repairDomFocus(reason: reason);
    });
  }

  bool _isFocusRequestCurrent(int request, _QsoFieldSlot slot) =>
      mounted && request == _focusRequest && slot == _activeField;

  /// Re-attaches the browser's text input when Flutter still owns the focus but
  /// the DOM does not.
  ///
  /// Only drift is repaired: when another widget owns the Flutter focus (a
  /// dialog, a button) the console must not steal it back.
  void _repairDomFocus({required String reason}) {
    if (!mounted || _inputLocked) {
      return;
    }

    final node = _nodeFor(_activeField);
    if (!node.hasFocus || isTextInputDomFocused) {
      return;
    }

    log.warn(
      'text input lost DOM focus; re-attaching',
      tag: 'input',
      fields: {'field': _activeField.name, 'reason': reason},
    );
    _forceReattach(node, reason: reason);
  }

  /// Verifies after the frame that the field really owns DOM text input. A
  /// `requestFocus()` that only updates the Flutter tree is exactly the "field
  /// looks focused but cannot be typed into" failure, so it is retried once
  /// with a fresh text input connection.
  void _verifyFocusRequest({
    required FocusNode node,
    required _QsoFieldSlot slot,
    required int request,
    required String reason,
  }) {
    _afterFrame(() {
      if (!_isFocusRequestCurrent(request, slot) || _nodeFor(slot) != node) {
        return;
      }
      if (!node.hasFocus || isTextInputDomFocused) {
        return;
      }

      log.warn(
        'text input not attached after focus',
        tag: 'input',
        fields: {'field': slot.name, 'reason': reason},
      );
      _forceReattach(node, reason: reason);
    });
  }

  /// Moves focus after the frame and verifies the browser attached its hidden
  /// input. Used by automatic focus effects (ESM fill, clear input).
  void _focusField(_QsoFieldSlot slot, String reason) {
    final request = ++_focusRequest;
    _activeField = slot;
    _afterFrame(() {
      if (!_isFocusRequestCurrent(request, slot)) {
        return;
      }
      final node = _nodeFor(slot)..requestFocus();
      _verifyFocusRequest(
        node: node,
        slot: slot,
        request: request,
        reason: reason,
      );
    });
  }

  /// Switches focus synchronously inside the Space key callback so the key is
  /// consumed and the caret never reaches the old field's platform text input.
  void _switchFocusNow(_QsoFieldSlot slot, String reason) {
    final request = ++_focusRequest;
    _activeField = slot;
    final node = _nodeFor(slot)..requestFocus();
    _verifyFocusRequest(
      node: node,
      slot: slot,
      request: request,
      reason: reason,
    );
  }

  void _forceReattach(FocusNode node, {required String reason}) {
    final slot = node == _callSignFocusNode
        ? _QsoFieldSlot.callSign
        : _QsoFieldSlot.exchange;
    final request = ++_focusRequest;
    _reattachRequest = request;
    _activeField = slot;
    node.unfocus();
    _afterFrame(() {
      if (!_isFocusRequestCurrent(request, slot) || _nodeFor(slot) != node) {
        if (_reattachRequest == request) {
          _reattachRequest = null;
        }
        return;
      }
      // The operator may have focused another control while our own unfocus
      // was waiting for the frame; never steal that focus back for a repair.
      final primaryFocus = FocusManager.instance.primaryFocus;
      if (primaryFocus != null &&
          primaryFocus != node &&
          primaryFocus is! FocusScopeNode) {
        if (_reattachRequest == request) {
          _reattachRequest = null;
        }
        return;
      }
      node.requestFocus();
      _afterFrame(() {
        if (_reattachRequest == request) {
          _reattachRequest = null;
        }
        if (!_isFocusRequestCurrent(request, slot) || _nodeFor(slot) != node) {
          return;
        }
        log.debug(
          'text input reattach result',
          tag: 'input',
          fields: {'attached': isTextInputDomFocused, 'reason': reason},
        );
      });
    });
  }

  /// Keeps the console in step with the session phase, the run state and the
  /// ignored-shortcut hint without manual stream subscriptions.
  void _registerListeners(AppLocalizations l10n) {
    ref.listen(sessionPhaseProvider, (previous, phase) {
      final locked = _locksInput(phase);
      // Pausing or ending the run invalidates any focus request that was still
      // waiting for its frame.
      if (locked || phase == ContestSessionPhase.idle) {
        _focusRequest++;
      }
      if (locked == _inputLocked) {
        return;
      }
      setState(() => _inputLocked = locked);
      // Unlocking re-opens the text input connection; verify it actually took.
      if (!locked) {
        _scheduleDomFocusRepair('resume');
      }
    });
    ref.listen(qsoConsoleStateProvider, (previous, next) {
      if (next.state == null) {
        _focusRequest++;
      }
      if (previous?.state != next.state) {
        _scheduleDomFocusRepair('state');
      }
    });
    // Explains a key press the current phase cannot use (today only `;`), so
    // it never reads as a dead key or a broken input method.
    ref.listen(ignoredShortcutProvider, (previous, next) {
      if (next.seq == previous?.seq ||
          next.event != OperationEvent.hisCallAndMyExchange) {
        return;
      }
      toastification.show(
        title: Text(l10n.hintNothingToSend),
        type: ToastificationType.info,
        style: ToastificationStyle.fillColored,
        autoCloseDuration: const Duration(seconds: 2),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    _registerListeners(l10n);

    return Listener(
      // Any pointer release inside the console is a chance to repair a text
      // input that the browser detached (e.g. after a tab switch). The handler
      // only acts when this console still owns the Flutter focus, so it cannot
      // steal focus from a dialog or another field.
      behavior: HitTestBehavior.translucent,
      onPointerUp: (_) => _scheduleDomFocusRepair('pointer'),
      child: Row(
        spacing: 10,
        children: [
          Expanded(
            flex: 34,
            child: _QsoField(
              fieldKey: const Key('call-field'),
              height: widget.fieldHeight,
              controller: _callSignEditorController,
              focusNode: _callSignFocusNode,
              locked: _inputLocked,
              label: l10n.callLabel,
              suffix: l10n.autoUppercase,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                UpperCaseTextFormatter(),
                LengthLimitingTextInputFormatter(maxCallsignLength),
                FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]')),
              ],
              onChanged: _onCallChanged,
            ),
          ),
          Expanded(
            flex: 9,
            child: _QsoField(
              fieldKey: const Key('rst-field'),
              height: widget.fieldHeight,
              controller: _rstEditorController,
              label: l10n.rstLabel,
              readOnly: true,
              focusable: false,
              striped: true,
              fillColor: scheme.surfaceContainerHighest,
              horizontalPadding: 10,
            ),
          ),
          Expanded(
            flex: 14,
            child: _SentExchangeField(height: widget.fieldHeight),
          ),
          Expanded(
            flex: 34,
            child: _QsoField(
              fieldKey: const Key('received-exchange-field'),
              height: widget.fieldHeight,
              controller: _exchangeEditorController,
              focusNode: _exchangeFocusNode,
              locked: _inputLocked,
              label: l10n.exchangeFieldLabel,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                UpperCaseTextFormatter(),
                FilteringTextInputFormatter.allow(
                  ref.watch(allowedExchangeRegexProvider) ??
                      RegExp('[A-Za-z0-9/]'),
                ),
              ],
              onChanged: _onExchangeChanged,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _callSignEditorController.dispose();
    _rstEditorController.dispose();
    _exchangeEditorController.dispose();
    _focusRequest++;
    _removeTextInputFocusWatch();
    _removeQsoComposingQuery();

    _callSignFocusNode.dispose();
    _exchangeFocusNode.dispose();
    super.dispose();
  }
}

class _QsoField extends StatelessWidget {
  const new({
    required this.height,
    required this.controller,
    required this.label,
    this.fieldKey,
    this.focusNode,
    this.readOnly = false,
    this.locked = false,
    this.focusable = true,
    this.striped = false,
    this.fillColor,
    this.suffix,
    this.suffixIcon,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.onChanged,
    this.horizontalPadding = 13,
  });

  final double height;
  final TextEditingController controller;
  final String label;
  final Key? fieldKey;
  final FocusNode? focusNode;
  final bool readOnly;

  /// Session-level lock (training paused). Unlike [readOnly] this keeps the
  /// enabled styling, so the field does not look broken while it is locked.
  final bool locked;

  /// Read-only projections (RST, sent exchange) must not join the Tab order or
  /// steal focus from the F2 → received-exchange flow.
  final bool focusable;

  /// Fixed-value cells use the prototype's faint diagonal hatch so the
  /// "cannot edit this here" affordance reads before the lock icon is noticed.
  final bool striped;
  final Color? fillColor;
  final String? suffix;
  final Widget? suffixIcon;

  /// Web text inputs announce this as `autocapitalize`, so a touch keyboard
  /// starts in the uppercase layout instead of the lowercase one.
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;

  /// Horizontal inset of the text inside the decorated box. The RST cell is
  /// the narrowest one and needs the extra room to keep two digits intact.
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = fillColor ?? scheme.surfaceContainerLowest;
    // The prototype gives fixed cells a stronger outline than editable ones.
    final borderColor = striped
        ? scheme.outline.withValues(alpha: 0.42)
        : scheme.outlineVariant;

    final field = SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (striped)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: CustomPaint(
                painter: _DiagonalHatchPainter(
                  background: fill,
                  hatch: scheme.onSurface.withValues(
                    alpha: scheme.brightness == Brightness.dark ? 0.05 : 0.034,
                  ),
                ),
              ),
            ),
          _buildTextField(context, fill: fill, borderColor: borderColor),
        ],
      ),
    );

    return ExcludeFocus(excluding: !focusable, child: field);
  }

  Widget _buildTextField(
    BuildContext context, {
    required Color fill,
    required Color borderColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      key: fieldKey,
      textInputAction: TextInputAction.none,
      autocorrect: false,
      enableSuggestions: false,
      // Desktop/web single-line fields otherwise select everything on refocus,
      // so the next Space replaces the whole draft before formatters run.
      selectAllOnFocus: false,
      controller: controller,
      focusNode: focusNode,
      readOnly: readOnly || locked,
      canRequestFocus: focusable,
      textCapitalization: textCapitalization,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      style: AppDataText.style(
        context,
        fontSize: height <= 58 ? 20 : 22,
        letterSpacing: 1.2,
        color: readOnly ? scheme.onSurfaceVariant : scheme.onSurface,
      ),
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        labelText: label,
        suffixText: suffix,
        suffixIcon: suffixIcon,
        suffixIconConstraints: const BoxConstraints(
          minWidth: 24,
          minHeight: 24,
        ),
        suffixStyle: Theme.of(context).textTheme.bodySmall,
        // The striped cell paints its own background so the hatch shows
        // through; the plain cells keep the decorated fill.
        filled: !striped,
        fillColor: striped ? null : fill,
        isDense: true,
        contentPadding: EdgeInsets.fromLTRB(
          horizontalPadding,
          20,
          horizontalPadding,
          8,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        labelStyle: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.4),
        floatingLabelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: readOnly ? scheme.onSurfaceVariant : scheme.primary,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          backgroundColor: fill,
        ),
      ),
    );
  }
}

/// Faint 45° stripes behind fixed-value cells, matching the prototype's
/// `repeating-linear-gradient(45deg, … 6px, hatch 6px 7px)`.
class _DiagonalHatchPainter extends CustomPainter {
  const new({required this.background, required this.hatch});

  final Color background;
  final Color hatch;

  /// 7px spacing measured perpendicular to the stripes = 7·√2 along x.
  static const _step = 9.9;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);

    final paint = Paint()
      ..color = hatch
      ..strokeWidth = 1;
    for (var offset = -size.height; offset < size.width; offset += _step) {
      canvas.drawLine(
        Offset(offset, 0),
        Offset(offset + size.height, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DiagonalHatchPainter oldDelegate) =>
      oldDelegate.background != background || oldDelegate.hatch != hatch;
}

/// Read-only projection of the operator's own exchange (N1MM's `SentNr`).
/// Its value always points at the next QSO and comes from the same builder as
/// the audio (`ContestManager.myExchangeFor`).
class _SentExchangeField extends ConsumerStatefulWidget {
  const new({required this.height});

  final double height;

  @override
  ConsumerState<_SentExchangeField> createState() => _SentExchangeFieldState();
}

class _SentExchangeFieldState extends ConsumerState<_SentExchangeField> {
  final _controller = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final manager = ref.read(contestManagerProvider);
    // Standby previews refresh on every persisted change.
    ref.watch(settingsStateProvider);
    final state = ref.watch(qsoConsoleStateProvider).state;
    final records = ref.watch(qsoRecordListProvider);

    final isRunning = state != null;
    // Standby previews the first QSO of the next session; while running the
    // raw row count (DUPE rows included) matches `_myExchange()`.
    final qsoNumber = isRunning ? records.length + 1 : 1;
    return _buildField(
      l10n,
      manager.myExchangeFor(qsoNumber),
      isRunning: isRunning,
    );
  }

  Widget _buildField(
    AppLocalizations l10n,
    String exchange, {
    required bool isRunning,
  }) {
    final display = exchange.isEmpty ? l10n.sentExchangeNotSet : exchange;
    if (_controller.text != display) _controller.text = display;

    return _QsoField(
      fieldKey: const Key('sent-exchange-field'),
      height: widget.height,
      controller: _controller,
      label: l10n.sentExchangeLabel,
      readOnly: true,
      focusable: false,
      striped: true,
      fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      suffixIcon: _SentExchangeLock(
        isRunning: isRunning,
        onPressed: _openSettings,
      ),
    );
  }

  void _openSettings() {
    // Only reachable on standby: a running session is locked by the settings
    // drawer itself, so the icon is disabled then.
    final settings = ref.read(appSettingsProvider);
    // Follow the effective contest so an armed replay opens the field the
    // upcoming session actually needs.
    final definition = ContestRegistry.byId(settings.effectiveContestId);
    final plan = definition.myExchangePlan(
      stationCallsign: settings.stationCallsign,
      dxccManager: ref.read(dxccManagerProvider),
    );
    final fieldId = plan.sendsSerial || plan.fields.isEmpty
        ? null
        : plan.fields.first.id;

    showSettingsSheet(
      context,
      focusFieldKey: fieldId == null
          ? null
          : SettingsFocusKeys.exchangeField(fieldId),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

class _SentExchangeLock extends StatelessWidget {
  const new({required this.isRunning, required this.onPressed});

  final bool isRunning;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: isRunning
          ? l10n.sentExchangeLockedRunningTooltip
          : l10n.sentExchangeLockedTooltip,
      child: GestureDetector(
        onTap: isRunning ? null : onPressed,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.only(left: 2, right: 6),
          child: Icon(
            Icons.lock_outline,
            size: 14,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends ConsumerWidget {
  const new({required this.onOperationEvent});

  final void Function(OperationEvent event) onOperationEvent;

  static const _gap = 8.0;

  /// Buttons keep a uniform, breathing-width cell; above this cap a wider
  /// console only adds whitespace instead of stretching each key.
  static const _maxButtonWidth = 280.0;

  /// Width kept free for the pinned keyboard-reference icon.
  static const _keyReferenceWidth = 32.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(functionKeysRevisionProvider);
    final settings = ref.read(appSettingsProvider);

    // Every action keeps its button even when the operator has unbound its
    // key: Spare only means "no key cap", so a mouse click still reaches
    // the action and the phase hints can point at a visible control.
    final keyByAction = <OperationAction, String>{
      for (final binding in functionKeysFromSettings(settings))
        if (!binding.isSpare) binding.action!: binding.key.label,
    };

    // The shortcut icon stays pinned to the right at every width. The
    // buttons share the rest of the row in at most two rows whose item
    // counts differ by one, so the last row never holds a single button
    // while the rows above it are full.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final available =
                  constraints.maxWidth - _gap - _keyReferenceWidth;
              final rows = _balancedRows(OperationAction.values);
              final buttonWidth = _buttonWidth(available, rows);

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: _gap,
                children: [
                  for (final row in rows)
                    Row(
                      spacing: _gap,
                      children: [
                        for (final action in row)
                          _ActionButton(
                            width: buttonWidth,
                            keyLabel: keyByAction[action],
                            action: action,
                            onPressed: () =>
                                onOperationEvent(operationEventFor(action)),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(width: _gap),
        _KeyReferenceButton(
          onPressed: () => showKeyReferenceDialog(
            context,
            settings: settings,
            canCustomize: !ref.read(isContestRunningProvider),
          ),
        ),
      ],
    );
  }
}

/// Splits the nine actions into one or two rows. At most five actions share
/// a row, so nine actions become 5 + 4 instead of one long, hard-to-scan row on
/// a wide console; the counts differ by one, so the last row never holds a
/// single button while the rows above it are full.
List<List<OperationAction>> _balancedRows(List<OperationAction> actions) {
  if (actions.isEmpty) {
    return const [];
  }

  final rowCount = (actions.length + 4) ~/ 5;
  final perRow = actions.length ~/ rowCount;
  final extra = actions.length % rowCount;
  final rows = <List<OperationAction>>[];
  var index = 0;

  for (var row = 0; row < rowCount; row++) {
    final take = perRow + (row < extra ? 1 : 0);
    rows.add(actions.sublist(index, index + take));
    index += take;
  }

  return rows;
}

/// One shared cell width for every row, so the rows line up as a grid. The
/// width is the narrowest cell that still fits the fullest row, capped at
/// [_ActionRow._maxButtonWidth].
double _buttonWidth(double available, List<List<OperationAction>> rows) {
  var width = double.infinity;

  for (final row in rows) {
    width = math.min(
      width,
      (available - _ActionRow._gap * (row.length - 1)) / row.length,
    );
  }

  return math.min(width, _ActionRow._maxButtonWidth);
}

class _ActionButton extends StatelessWidget {
  const new({
    required this.width,
    required this.keyLabel,
    required this.action,
    required this.onPressed,
  });

  final double width;
  final String? keyLabel;
  final OperationAction action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final label = keyLabel;

    return Tooltip(
      message: action == OperationAction.wipe
          ? l10n.keyTipClearInput
          : label == null
          ? action.label
          : l10n.sendTooltip('$label ${action.label}'),
      child: SizedBox(
        width: width,
        child: Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onPressed,
            canRequestFocus: false,
            borderRadius: BorderRadius.circular(12),
            hoverColor: Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.12),
              scheme.surfaceContainerHighest,
            ),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (label != null) ...[
                    _Kbd(label: label),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      action.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyReferenceButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: IconButton(
        tooltip: AppLocalizations.of(context).keyboardReference,
        padding: EdgeInsets.zero,
        iconSize: 18,
        onPressed: onPressed,
        icon: const Icon(Icons.keyboard_outlined),
      ),
    );
  }
}

class _Kbd extends StatelessWidget {
  const new({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        label,
        style: AppDataText.style(
          context,
          fontSize: 10,
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
