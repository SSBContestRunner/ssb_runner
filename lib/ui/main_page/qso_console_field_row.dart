import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/input/text_input_focus.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';
import 'package:ssb_runner/ui/main_page/qso_dom_focus.dart';
import 'package:ssb_runner/ui/main_page/qso_field.dart';
import 'package:ssb_runner/ui/main_page/sent_exchange_field.dart';

/// The four console cells (call, RST, sent and received) in N1MM order.
///
/// Owns the text controllers, the focus nodes and the web text-input repair.
/// [locked] freezes text entry while the session is paused or resuming.
class QsoConsoleFieldRow extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.fieldHeight,
    required this.locked,
    this.running = false,
  });

  final double fieldHeight;
  final bool locked;
  final bool running;

  @override
  ConsumerState<QsoConsoleFieldRow> createState() => _QsoConsoleFieldRowState();
}

class _QsoConsoleFieldRowState extends ConsumerState<QsoConsoleFieldRow>
    with QsoDomFocus<QsoConsoleFieldRow> {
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

  @override
  bool get inputLocked => widget.locked;

  @override
  FocusNode nodeFor(QsoFieldSlot slot) =>
      slot == QsoFieldSlot.callSign ? _callSignFocusNode : _exchangeFocusNode;

  @override
  void initState() {
    super.initState();
    _callSignFocusNode.addListener(
      () => _onFocusChanged(QsoFieldSlot.callSign),
    );
    _exchangeFocusNode.addListener(
      () => _onFocusChanged(QsoFieldSlot.exchange),
    );
    // Subscribing is a lifecycle side effect: doing it inside build() would
    // re-run it on every rebuild once the first attempt throws.
    _attachInputControl();
    // A web build reports window focus, tab visibility and pointer releases;
    // the native stub never invokes the callback, so the repair it triggers is
    // covered through the pointer-up and state-change paths instead. Both
    // entry points share [_repairDomFocus] so one covered line serves the
    // browser-only callback.
    _removeTextInputFocusWatch = installTextInputFocusWatch(_repairDomFocus);
    _removeQsoComposingQuery = ref
        .read(contestInputHandlerProvider)
        .registerQsoComposingQuery(_isQsoComposing);
  }

  /// Schedules a repair of a browser text input the operator may have lost.
  void _repairDomFocus([String reason = 'window']) =>
      scheduleDomFocusRepair(reason);

  @override
  void didUpdateWidget(QsoConsoleFieldRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!oldWidget.locked && widget.locked) ||
        (oldWidget.running && !widget.running)) {
      invalidatePendingFocus();
    }
    // Unlocking re-opens the text input connection; verify it actually took.
    if (oldWidget.locked && !widget.locked) {
      scheduleDomFocusRepair('resume');
    }
  }

  void _attachInputControl() {
    ref.read(qsoInputControlProvider.notifier).callback = (inputControl) {
      _inputControlMap[inputControl]?.call();
    };
  }

  void _fillRst() {
    // RST is fixed at 59, so F2 only moves the caret to the received exchange.
    focusField(QsoFieldSlot.exchange, 'fillRst');
  }

  void _clearInput() {
    _callSignEditorController.clear();
    _exchangeEditorController.clear();

    focusField(QsoFieldSlot.callSign, 'clear');
  }

  TextEditingController _controllerFor(QsoFieldSlot slot) =>
      slot == QsoFieldSlot.callSign
      ? _callSignEditorController
      : _exchangeEditorController;

  bool _isQsoComposing() {
    if (!mounted) {
      return false;
    }
    if (_callSignFocusNode.hasPrimaryFocus) {
      return hasOpenComposition(_callSignEditorController.value);
    }
    if (_exchangeFocusNode.hasPrimaryFocus) {
      return hasOpenComposition(_exchangeEditorController.value);
    }
    return false;
  }

  KeyEventResult _onQsoFieldKey(FocusNode node, KeyEvent event) {
    final functionResult = consumeBareFunctionKey(node, event);
    if (functionResult == KeyEventResult.handled) {
      return functionResult;
    }
    if (!_canHandleSpaceKey(node, event)) {
      return KeyEventResult.ignored;
    }
    final source = node == _callSignFocusNode
        ? QsoFieldSlot.callSign
        : QsoFieldSlot.exchange;
    if (hasOpenComposition(_controllerFor(source).value)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent) {
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) {
      _handleSpaceDown(source);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _canHandleSpaceKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.space || !node.hasPrimaryFocus) {
      return false;
    }
    if (!widget.running || inputLocked) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    return !keyboard.isShiftPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed;
  }

  void _handleSpaceDown(QsoFieldSlot source) {
    final target = source == QsoFieldSlot.callSign
        ? QsoFieldSlot.exchange
        : QsoFieldSlot.callSign;
    collapseSelectionAtExtent(_controllerFor(target));
    switchFocusNow(target, 'space');
  }

  void _onFocusChanged(QsoFieldSlot slot) {
    if (!mounted) {
      return;
    }

    final node = nodeFor(slot);
    if (node.hasFocus) {
      if (activeField != slot) {
        activeField = slot;
        invalidatePendingFocus();
      }
    } else {
      _uppercaseOnBlur(slot);
      handleFieldBlur();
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
  void _uppercaseOnBlur(QsoFieldSlot slot) {
    if (inputLocked) {
      return;
    }

    final isCallSign = slot == QsoFieldSlot.callSign;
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    // A state change moves the QSO phase, which can move the browser's text
    // input; verify it after the frame.
    ref.listen(qsoConsoleStateProvider, (previous, next) {
      if (next.state == null) {
        invalidatePendingFocus();
      }
      if (previous?.state != next.state) {
        scheduleDomFocusRepair('state');
      }
    });

    return Listener(
      // Any pointer release inside the console is a chance to repair a text
      // input that the browser detached (e.g. after a tab switch). The handler
      // only acts when this console still owns the Flutter focus, so it cannot
      // steal focus from a dialog or another field.
      behavior: HitTestBehavior.translucent,
      onPointerUp: (_) => _repairDomFocus('pointer'),
      child: Row(
        spacing: 10,
        children: [
          Expanded(flex: 34, child: _buildCallField(l10n)),
          Expanded(flex: 9, child: _buildRstField(l10n, scheme)),
          Expanded(
            flex: 14,
            child: SentExchangeField(height: widget.fieldHeight),
          ),
          Expanded(flex: 34, child: _buildExchangeField(l10n)),
        ],
      ),
    );
  }

  Widget _buildCallField(AppLocalizations l10n) => QsoField(
    style: (
      height: widget.fieldHeight,
      striped: false,
      fillColor: null,
      horizontalPadding: 13,
    ),
    content: (
      fieldKey: const Key('call-field'),
      label: l10n.callLabel,
      suffix: l10n.autoUppercase,
      suffixIcon: null,
    ),
    editing: (
      controller: _callSignEditorController,
      focusNode: _callSignFocusNode,
      readOnly: false,
      locked: inputLocked,
      focusable: true,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: [
        UpperCaseTextFormatter(),
        LengthLimitingTextInputFormatter(maxCallsignLength),
        FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]')),
      ],
      onChanged: _onCallChanged,
    ),
  );

  Widget _buildRstField(AppLocalizations l10n, ColorScheme scheme) => QsoField(
    style: (
      height: widget.fieldHeight,
      striped: true,
      fillColor: scheme.surfaceContainerHighest,
      horizontalPadding: 10,
    ),
    content: (
      fieldKey: const Key('rst-field'),
      label: l10n.rstLabel,
      suffix: null,
      suffixIcon: null,
    ),
    editing: (
      controller: _rstEditorController,
      focusNode: null,
      readOnly: true,
      locked: false,
      focusable: false,
      textCapitalization: TextCapitalization.none,
      inputFormatters: null,
      onChanged: null,
    ),
  );

  Widget _buildExchangeField(AppLocalizations l10n) => QsoField(
    style: (
      height: widget.fieldHeight,
      striped: false,
      fillColor: null,
      horizontalPadding: 13,
    ),
    content: (
      fieldKey: const Key('received-exchange-field'),
      label: l10n.exchangeFieldLabel,
      suffix: null,
      suffixIcon: null,
    ),
    editing: (
      controller: _exchangeEditorController,
      focusNode: _exchangeFocusNode,
      readOnly: false,
      locked: inputLocked,
      focusable: true,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: [
        UpperCaseTextFormatter(),
        FilteringTextInputFormatter.allow(
          ref.watch(allowedExchangeRegexProvider) ?? RegExp('[A-Za-z0-9/]'),
        ),
      ],
      onChanged: _onExchangeChanged,
    ),
  );

  @override
  void dispose() {
    _callSignEditorController.dispose();
    _rstEditorController.dispose();
    _exchangeEditorController.dispose();
    invalidatePendingFocus();
    _removeTextInputFocusWatch();
    _removeQsoComposingQuery();

    _callSignFocusNode.dispose();
    _exchangeFocusNode.dispose();
    super.dispose();
  }
}
