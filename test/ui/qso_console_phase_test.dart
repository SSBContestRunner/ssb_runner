import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_run_spec.dart';
import 'package:ssb_runner/contest_run/new/contest_running_manager.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/qso_console.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

import '../helpers/riverpod_test_harness.dart';
import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  final hints = <(SingleCallRunState, String, bool)>[
    (
      WaitingCallCopy(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'Listening — copy his call, then Enter',
      true,
    ),
    (
      HeRepeatingCall(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        lastSentCall: 'A1AAA',
      ),
      'Call not copied — press Enter to submit, or AGN to repeat',
      true,
    ),
    (
      HeAskingMyExchange(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        lastSentCall: 'A1AAA',
        isPlayMyCall: false,
      ),
      'He wants your serial — type it, Enter to send; CQ abandons the round',
      true,
    ),
    (
      WaitingHisExchange(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        lastSentCall: 'A1AAA',
      ),
      'Report sent — type his serial, then Enter; AGN repeats',
      true,
    ),
    (
      SendingMyReport(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        draft: const MyReportDraft(
          submitCall: 'A1AAA',
          myExchange: '59 001',
          includeCall: false,
        ),
        returnState: WaitingCallCopy(
          copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        ),
      ),
      'Sending your report…',
      true,
    ),
    (
      SigningOff(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        submission: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'QSO complete — starting the next one',
      false,
    ),
    (
      SpListeningCq(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'Listening — Enter to pounce, CQ for another CQ',
      false,
    ),
    (
      SpWaitingHisExchange(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
      ),
      'He answered — copy his serial, then Enter; AGN repeats',
      false,
    ),
    (
      SpSigningOff(
        copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        submission: const QsoPair(call: 'A1AAA', exchange: '59 001'),
        myExchange: '59 001',
      ),
      'Signing off — the next CQ follows',
      false,
    ),
  ];

  for (final (state, hint, canAbandon) in hints) {
    testWidgets('${state.runtimeType} shows its own hint', (tester) async {
      final harness = await _Harness.create(state: state);

      await harness.pump(tester);

      expect(find.byKey(const Key('phase-hint')), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(
        find.text('Abandon round'),
        canAbandon ? findsOneWidget : findsNothing,
        reason: 'only a mid-QSO phase can be abandoned',
      );
      expect(tester.takeException(), isNull);
      await harness.tearDown(tester);
    });
  }

  testWidgets('ending the run hides the hint row again', (tester) async {
    final harness = await _Harness.create();
    await harness.pump(tester);

    expect(find.byKey(const Key('phase-hint')), findsOneWidget);

    harness.pushRunning(false);
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('phase-hint')), findsNothing);
    expect(find.text('Abandon round'), findsNothing);
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  for (final platform in const [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'Space down, repeats and up consume once and switch focus exactly once',
      variant: TargetPlatformVariant.only(platform),
      (tester) async {
        final harness = await _Harness.create();
        await harness.pump(tester);
        _installGlobalKeys(KeyEventHandler());
        await _prefill(tester, harness);

        final edits = <String>[];
        harness.inputHandler.onInputChanged = () => edits.add('manual');
        addTearDown(() => harness.inputHandler.onInputChanged = null);

        expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
        expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.space), isTrue);
        await tester.pump();
        expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
        _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
        _expectCollapsedCaret(tester, _exchangeKey, 1);
        expect(edits, isEmpty);

        for (var repeat = 0; repeat < 10; repeat++) {
          expect(
            await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space),
            isTrue,
            reason: 'repeat $repeat must be consumed without switching',
          );
          await tester.pump();
          expect(
            _node(tester, _exchangeKey).hasPrimaryFocus,
            isTrue,
            reason: 'repeat $repeat must not toggle back to callsign',
          );
          _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
        }

        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
        _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
        expect(edits, isEmpty);

        await harness.tearDown(tester);
      },
    );

    testWidgets(
      'repeated Space round trips keep both drafts and collapsed carets',
      variant: TargetPlatformVariant.only(platform),
      (tester) async {
        final harness = await _Harness.create();
        await harness.pump(tester);
        _installGlobalKeys(KeyEventHandler());
        await _prefill(tester, harness);
        final revision = harness.inputHandler.editRevision;
        var edits = 0;
        harness.inputHandler.onInputChanged = () => edits++;
        addTearDown(() => harness.inputHandler.onInputChanged = null);

        // First press goes to exchange, then five complete round trips end back
        // on the callsign; every press is a separate down/up pair.
        for (var press = 0; press < 11; press++) {
          await _spaceTap(tester);
          final onExchange = press.isEven;
          expect(
            _node(tester, onExchange ? _exchangeKey : _callKey).hasPrimaryFocus,
            isTrue,
            reason:
                'press $press should land on '
                '${onExchange ? 'exchange' : 'callSign'}',
          );
          _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
          _expectCollapsedCaret(
            tester,
            onExchange ? _exchangeKey : _callKey,
            onExchange ? 1 : 2,
          );
        }
        expect(edits, 0);
        expect(harness.inputHandler.editRevision, revision);
        expect(tester.takeException(), isNull);

        await harness.tearDown(tester);
      },
    );

    testWidgets(
      'manual selection survives leaving a field and collapses on return',
      variant: TargetPlatformVariant.only(platform),
      (tester) async {
        final harness = await _Harness.create();
        await harness.pump(tester);
        _installGlobalKeys(KeyEventHandler());
        await _prefill(tester, harness);

        final callController = _controller(tester, _callKey)
          ..selection = const TextSelection(baseOffset: 0, extentOffset: 5);
        await tester.pump();
        expect(callController.selection.isCollapsed, isFalse);

        await _spaceTap(tester);
        expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
        expect(callController.text, 'K1ABC');
        expect(harness.inputHandler.hisCall, 'K1ABC');
        expect(callController.selection.baseOffset, 0);
        expect(callController.selection.extentOffset, 5);

        await _spaceTap(tester);
        expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
        expect(callController.text, 'K1ABC');
        _expectCollapsedCaret(tester, _callKey, 5);

        // A manual selection is still replaced by the next ordinary character.
        callController.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.pump();
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'X',
            selection: TextSelection.collapsed(offset: 1),
          ),
        );
        await tester.pump();
        expect(callController.text, 'X');
        expect(harness.inputHandler.hisCall, 'X');
        expect(tester.takeException(), isNull);

        await harness.tearDown(tester);
      },
    );
  }

  testWidgets(
    'empty, maximum-length and leading-zero drafts keep carets in bounds',
    (tester) async {
      final harness = await _Harness.create();
      await harness.pump(tester);
      _installGlobalKeys(KeyEventHandler());

      // Empty callsign keeps its empty draft and zero offset.
      await tester.enterText(find.byKey(_exchangeKey), '123');
      await tester.pump();
      _node(tester, _callKey).requestFocus();
      await tester.pump();
      await tester.pump();
      expect(_controller(tester, _callKey).text, isEmpty);
      await _spaceTap(tester);
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
      _expectDraft(tester, harness, call: '', exchange: '123');
      expect(
        _controller(tester, _callKey).selection,
        const TextSelection.collapsed(offset: 0),
      );
      await _spaceTap(tester);
      expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
      expect(
        _controller(tester, _callKey).selection,
        const TextSelection.collapsed(offset: 0),
      );

      // A maximum-length callsign keeps all characters and a clamped caret.
      final maxCall = 'A' * maxCallsignLength;
      await tester.enterText(find.byKey(_callKey), maxCall);
      await tester.pump();
      final callController = _controller(tester, _callKey)
        ..selection = TextSelection.collapsed(offset: maxCall.length);
      await tester.pump();
      await _spaceTap(tester);
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
      _expectDraft(tester, harness, call: maxCall, exchange: '123');
      await _spaceTap(tester);
      expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
      expect(callController.text, maxCall);
      expect(callController.selection.isCollapsed, isTrue);
      expect(callController.selection.extentOffset, maxCall.length);

      // A serial starting with zero is neither rewritten nor reordered.
      await tester.enterText(find.byKey(_exchangeKey), '001');
      await tester.pump();
      _controller(tester, _exchangeKey).selection =
          const TextSelection.collapsed(offset: 0);
      _node(tester, _callKey).requestFocus();
      await tester.pump();
      await tester.pump();
      await _spaceTap(tester);
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
      _expectDraft(tester, harness, call: maxCall, exchange: '001');
      _expectCollapsedCaret(tester, _exchangeKey, 0);
      await _spaceTap(tester);
      expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
      _expectDraft(tester, harness, call: maxCall, exchange: '001');

      await harness.tearDown(tester);
    },
  );

  testWidgets('read-only RST and sent exchange cells never take focus', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);
    _installGlobalKeys(KeyEventHandler());
    await _prefill(tester, harness);

    final rst = tester.widget<TextField>(find.byKey(const Key('rst-field')));
    final sent = tester.widget<TextField>(
      find.byKey(const Key('sent-exchange-field')),
    );
    expect(rst.canRequestFocus, isFalse);
    expect(sent.canRequestFocus, isFalse);
    expect(
      tester.widget<TextField>(find.byKey(_callKey)).canRequestFocus,
      isTrue,
    );
    expect(
      tester.widget<TextField>(find.byKey(_exchangeKey)).canRequestFocus,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('rst-field')), warnIfMissed: false);
    await tester.pump();
    await tester.tap(
      find.byKey(const Key('sent-exchange-field')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);

    await _spaceTap(tester);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
    await _spaceTap(tester);
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets(
    'buttons, dialogs and other inputs keep their own focus and Space',
    (tester) async {
      final externalFocus = FocusNode(debugLabel: 'externalInput');
      final buttonFocus = FocusNode(debugLabel: 'externalButton');
      final dialogFocus = FocusNode(debugLabel: 'dialogButton');
      final externalController = TextEditingController();
      addTearDown(() {
        externalFocus.dispose();
        buttonFocus.dispose();
        dialogFocus.dispose();
        externalController.dispose();
      });
      var buttonPresses = 0;
      var dialogPresses = 0;

      final harness = await _Harness.create();
      await harness.pump(
        tester,
        companion: Column(
          children: [
            TextField(focusNode: externalFocus, controller: externalController),
            TextButton(
              focusNode: buttonFocus,
              onPressed: () => buttonPresses++,
              child: const Text('External action'),
            ),
            Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      content: TextButton(
                        focusNode: dialogFocus,
                        onPressed: () {
                          dialogPresses++;
                          Navigator.of(context).pop();
                        },
                        child: const Text('Dialog action'),
                      ),
                    ),
                  );
                },
                child: const Text('Open dialog'),
              ),
            ),
          ],
        ),
      );
      _installGlobalKeys(KeyEventHandler());
      await _prefill(tester, harness);

      // Another text field focused: Space never moves the QSO console.
      externalFocus.requestFocus();
      await tester.pump();
      expect(externalFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(externalFocus.hasPrimaryFocus, isTrue);
      expect(_node(tester, _callKey).hasPrimaryFocus, isFalse);
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
      _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');

      // A focused button activates on Space and the console does not steal focus.
      buttonFocus.requestFocus();
      await tester.pump();
      await _sendSpace(tester);
      expect(buttonPresses, 1, reason: 'Space must still activate the button');
      expect(buttonFocus.hasPrimaryFocus, isTrue);
      expect(_node(tester, _callKey).hasPrimaryFocus, isFalse);
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
      _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');

      // A dialog owns focus the same way.
      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      dialogFocus.requestFocus();
      await tester.pump();
      expect(dialogFocus.hasPrimaryFocus, isTrue);
      await _sendSpace(tester);
      await tester.pumpAndSettle();
      expect(dialogPresses, 1);
      expect(_node(tester, _callKey).hasPrimaryFocus, isFalse);
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
      _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
      expect(tester.takeException(), isNull);

      await harness.tearDown(tester);
    },
  );

  testWidgets('pause and resume countdown block Space until running again', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);
    _installGlobalKeys(KeyEventHandler());
    await _prefill(tester, harness);

    harness.pushSessionPhase(ContestSessionPhase.paused);
    await tester.pump();
    await _sendSpace(tester);
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
    _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');

    harness.pushSessionPhase(ContestSessionPhase.resuming);
    await tester.pump();
    await _sendSpace(tester);
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
    _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');

    harness.pushSessionPhase(ContestSessionPhase.running);
    await tester.pump();
    await _spaceTap(tester);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
    _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('standby blocks Space and the first press after start works', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);
    _installGlobalKeys(KeyEventHandler());
    await _prefill(tester, harness);

    harness.pushRunning(false);
    await tester.pump();
    await tester.pump();
    await _sendSpace(tester);
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
    _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');

    harness.pushRunning(true);
    await tester.pump();
    await tester.pump();
    await _spaceTap(tester);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
    _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('modifier combinations leave Space to the platform', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);
    _installGlobalKeys(KeyEventHandler());
    await _prefill(tester, harness);

    for (final modifier in const [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(
        _node(tester, _callKey).hasPrimaryFocus,
        isTrue,
        reason: '${modifier.debugName} + Space must not switch',
      );
      expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
      _expectDraft(tester, harness, call: 'K1ABC', exchange: '123');
    }

    await _spaceTap(tester);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('an active IME composition keeps Space for candidate selection', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);
    _installGlobalKeys(KeyEventHandler());
    await _prefill(tester, harness);

    final callController = _controller(tester, _callKey)
      ..value = const TextEditingValue(
        text: 'K1a',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
    await tester.pump();
    expect(harness.inputHandler.isQsoComposing, isTrue);

    await _sendSpace(tester);
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isFalse);
    expect(callController.value.text, 'K1a');
    expect(callController.value.composing, const TextRange(start: 0, end: 3));

    callController.value = callController.value.copyWith(
      composing: TextRange.empty,
    );
    await tester.pump();
    expect(harness.inputHandler.isQsoComposing, isFalse);
    await _spaceTap(tester);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);

    final exchangeController = _controller(tester, _exchangeKey)
      ..value = const TextEditingValue(
        text: '12a',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
    await tester.pump();
    expect(harness.inputHandler.isQsoComposing, isTrue);
    await _sendSpace(tester);
    expect(_node(tester, _exchangeKey).hasPrimaryFocus, isTrue);
    expect(exchangeController.value.text, '12a');
    expect(
      exchangeController.value.composing,
      const TextRange(start: 0, end: 3),
    );

    exchangeController.value = exchangeController.value.copyWith(
      composing: TextRange.empty,
    );
    await tester.pump();
    expect(harness.inputHandler.isQsoComposing, isFalse);
    await _spaceTap(tester);
    expect(_node(tester, _callKey).hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('the contest type decides which received characters are kept', (
    tester,
  ) async {
    final harness = await _Harness.create();
    await harness.pump(tester);

    final exchange = find.byKey(const Key('received-exchange-field'));
    await tester.enterText(exchange, 'K1.AB');
    await tester.pump();
    expect(
      tester.widget<TextField>(exchange).controller!.text,
      'K1AB',
      reason: 'the default exchange never accepts a dot',
    );

    harness.pushContestType(_DotFriendlyContestType());
    await tester.pump();

    await tester.enterText(exchange, 'K1.AB');
    await tester.pump();
    expect(
      tester.widget<TextField>(exchange).controller!.text,
      'K1.AB',
      reason: 'a contest that allows a dot must keep it',
    );
    expect(tester.takeException(), isNull);
  });
}

const _callKey = Key('call-field');
const _exchangeKey = Key('received-exchange-field');

/// Installs the same global keyboard hook the running manager owns and removes
/// the exact callback on teardown.
void _installGlobalKeys(KeyEventHandler handler) {
  bool onKeyEvent(KeyEvent event) => handler.onKeyEvent(event);
  ServicesBinding.instance.keyboard.addHandler(onKeyEvent);
  addTearDown(() {
    ServicesBinding.instance.keyboard.removeHandler(onKeyEvent);
  });
}

TextField _field(WidgetTester tester, Key key) =>
    tester.widget<TextField>(find.byKey(key));

TextEditingController _controller(WidgetTester tester, Key key) =>
    _field(tester, key).controller!;

FocusNode _node(WidgetTester tester, Key key) => _field(tester, key).focusNode!;

void _expectCollapsedCaret(WidgetTester tester, Key key, int offset) {
  final selection = _controller(tester, key).selection;
  expect(selection.isCollapsed, isTrue, reason: '$key caret must be collapsed');
  expect(selection.baseOffset, offset, reason: '$key caret offset');
  expect(selection.extentOffset, offset, reason: '$key caret extent');
}

void _expectDraft(
  WidgetTester tester,
  _Harness harness, {
  required String call,
  required String exchange,
}) {
  expect(_controller(tester, _callKey).text, call);
  expect(_controller(tester, _exchangeKey).text, exchange);
  expect(harness.inputHandler.hisCall, call);
  expect(harness.inputHandler.exchange, exchange);
}

Future<void> _prefill(
  WidgetTester tester,
  _Harness harness, {
  String call = 'K1ABC',
  String exchange = '123',
  int callCaret = 2,
  int exchangeCaret = 1,
}) async {
  if (call.isNotEmpty) {
    await tester.enterText(find.byKey(_callKey), call);
    await tester.pump();
  }
  if (exchange.isNotEmpty) {
    await tester.enterText(find.byKey(_exchangeKey), exchange);
    await tester.pump();
  }

  final callController = _controller(tester, _callKey);
  final exchangeController = _controller(tester, _exchangeKey);
  final callNode = _node(tester, _callKey)..requestFocus();
  await tester.pump();
  await tester.pump();
  callController.selection = TextSelection.collapsed(
    offset: callCaret.clamp(0, callController.text.length),
  );
  exchangeController.selection = TextSelection.collapsed(
    offset: exchangeCaret.clamp(0, exchangeController.text.length),
  );
  await tester.pump();
  expect(callNode.hasPrimaryFocus, isTrue);
  _expectDraft(tester, harness, call: call, exchange: exchange);
}

Future<void> _spaceTap(WidgetTester tester) async {
  final handled = await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
  await tester.pump();
  await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
  await tester.pump();
  expect(handled, isTrue, reason: 'Space down should be consumed by the field');
}

Future<void> _sendSpace(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
  await tester.pump();
  await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
  await tester.pump();
}

class _DotFriendlyContestType implements ContestType {
  @override
  RegExp get allowExchangeRegex => RegExp('[A-Za-z0-9/.]');

  @override
  ExchangeManager get exchangeManager => throw UnimplementedError();

  @override
  ScoreCalculator get scoreCalculator => throw UnimplementedError();

  @override
  String buildMyExchange(int qsoNumber) => '59 001';

  @override
  String formatExchangeForAudio(String exchange) => exchange;
}

/// Boots straight into the ready state so the console sees the same settings
/// and session gates a running app has.
class _ReadyAppBootNotifier extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}

class _Harness {
  new({
    required this.manager,
    required this.running,
    required this.inputHandler,
    required this.settings,
  });

  static Future<_Harness> create({
    SingleCallRunState? state,
    TrainingDifficulty difficulty = TrainingDifficulty.beginner,
  }) async {
    final settings = await createTestSettings();
    final dataManager = buildTestDataManager(settings);
    final manager = _ConsoleManager(contestDataManager: dataManager);
    return _Harness(
      manager: manager,
      running: _FakeRunningManager(state: state, difficulty: difficulty),
      inputHandler: dataManager.inputHandler,
      settings: settings,
    );
  }

  final _ConsoleManager manager;
  final _FakeRunningManager running;
  final ContestInputHandler inputHandler;
  final AppSettings settings;

  Future<void> pump(WidgetTester tester, {Widget? companion}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    manager.contestRunningManager = running;

    await pumpScopedApp(
      tester,
      Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(width: 668, child: QsoConsole()),
            if (companion != null) Expanded(child: companion),
          ],
        ),
      ),
      overrides: [
        appBootProvider.overrideWith(() => _ReadyAppBootNotifier(settings)),
        appDatabaseProvider.overrideWithValue(neverOpenedDatabase),
        dxccManagerProvider.overrideWithValue(
          DxccManager(database: neverOpenedDatabase),
        ),
        contestManagerProvider.overrideWithValue(manager),
        contestInputHandlerProvider.overrideWithValue(inputHandler),
        qsoRecordListProvider.overrideWith(
          () => FakeQsoRecordListNotifier(const []),
        ),
      ],
    );
    await tester.pump();
    // The running session arrives through the broadcast stream.
    manager.pushRunning(true);
    await tester.pump();
    await tester.pump();
  }

  void pushRunning(bool value) => manager.pushRunning(value);

  void pushSessionPhase(ContestSessionPhase phase) =>
      manager.pushSessionPhase(phase);

  void pushContestType(ContestType type) => manager.pushContestType(type);

  Future<void> tearDown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    manager.dispose();
  }
}

class _ConsoleManager extends ContestManager {
  new({required super.contestDataManager});

  final _running = StreamController<bool>.broadcast();
  final _contestTypes = StreamController<ContestType>.broadcast();
  final _sessionPhases = StreamController<ContestSessionPhase>.broadcast();
  bool _isRunning = false;
  ContestSessionPhase _sessionPhase = ContestSessionPhase.idle;

  @override
  Stream<bool> get isContestRunningStream => _running.stream;

  @override
  Stream<ContestType> get contestTypeStream => _contestTypes.stream;

  @override
  bool get isContestRunning => _isRunning;

  @override
  ContestSessionPhase get sessionPhase => _sessionPhase;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _sessionPhases.stream;

  void pushRunning(bool value) {
    _isRunning = value;
    _setSessionPhase(
      value ? ContestSessionPhase.running : ContestSessionPhase.idle,
    );
    _running.add(value);
  }

  void pushSessionPhase(ContestSessionPhase phase) => _setSessionPhase(phase);

  void _setSessionPhase(ContestSessionPhase phase) {
    if (_sessionPhase == phase) {
      return;
    }
    _sessionPhase = phase;
    _sessionPhases.add(phase);
  }

  void pushContestType(ContestType type) => _contestTypes.add(type);

  @override
  void dispose() {
    unawaited(_running.close());
    unawaited(_contestTypes.close());
    unawaited(_sessionPhases.close());
  }
}

class _FakeRunningManager
    with WidgetsBindingObserver
    implements ContestRunningManager {
  new({
    SingleCallRunState? state,
    TrainingDifficulty difficulty = TrainingDifficulty.beginner,
  }) : _trainingDifficulty = difficulty,
       _state =
           state ??
           WaitingCallCopy(
             copied: const QsoPair(call: 'A1AAA', exchange: '59 001'),
           );

  final TrainingDifficulty _trainingDifficulty;
  final SingleCallRunState _state;

  @override
  final String runId = 'test-run';

  @override
  ContestRunSpec get spec => ContestRunSpec(
    runId: runId,
    mode: TrainingMode.run,
    difficulty: difficulty,
    seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 0),
  );

  @override
  ContestEngineDeps get deps => throw UnimplementedError();

  @override
  ContestRunCallbacks get callbacks => throw UnimplementedError();

  @override
  AppLifecyclePort get lifecycle => throw UnimplementedError();

  @override
  ResolvedDifficulty get difficulty =>
      _trainingDifficulty.resolve(TrainingMode.run);

  @override
  SingleCallRunState get currentState => _state;

  @override
  Stream<SingleCallRunState> get stateStream =>
      const Stream<SingleCallRunState>.empty();

  @override
  Stream<OperationEvent> get ignoredShortcutStream =>
      const Stream<OperationEvent>.empty();

  @override
  ContestOperationEventHandler get contestOperationEventHandler =>
      _operationHandler;

  @override
  ScoreManager get scoreManager => throw UnimplementedError();

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  void stop() {}

  final _operationHandler = _FakeOperationHandler();
}

class _FakeOperationHandler implements ContestOperationEventHandler {
  final List<OperationEvent> events = <OperationEvent>[];

  @override
  ContestOperationContext get context => throw UnimplementedError();

  @override
  ContestInputHandler get input => throw UnimplementedError();

  @override
  List<QsoEffect>? Function(QsoCommand command) get onDispatch =>
      throw UnimplementedError();

  @override
  Future<bool> handleOperationEvent(OperationEvent event) async {
    events.add(event);
    return true;
  }

  @override
  Future<void> dispatch(QsoCommand command) async {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  void dispose() {}
}
