import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/ui/main_page/qso_dom_focus.dart';

/// The two detached-input flags a browser can report independently.
class _Controls {
  new({this.attached = false, this.locked = false});

  /// Mirrors `isTextInputDomFocused`; false reproduces a detached web input.
  bool attached;
  bool locked;
}

class _FocusHost extends StatefulWidget {
  const new({super.key, required this.controls});

  final _Controls controls;

  @override
  State<_FocusHost> createState() => _FocusHostState();
}

class _FocusHostState extends State<_FocusHost> with QsoDomFocus<_FocusHost> {
  final callNode = FocusNode(debugLabel: 'call');
  final exchangeNode = FocusNode(debugLabel: 'exchange');
  final externalNode = FocusNode(debugLabel: 'external');

  @override
  bool get inputLocked => widget.controls.locked;

  @override
  bool get textInputAttached => widget.controls.attached;

  @override
  FocusNode nodeFor(QsoFieldSlot slot) => switch (slot) {
    QsoFieldSlot.callSign => callNode,
    QsoFieldSlot.exchange => exchangeNode,
  };

  @override
  void dispose() {
    callNode.dispose();
    exchangeNode.dispose();
    externalNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TextField(key: const Key('call'), focusNode: callNode),
            TextField(key: const Key('exchange'), focusNode: exchangeNode),
            TextField(key: const Key('external'), focusNode: externalNode),
          ],
        ),
      ),
    );
  }
}

void main() {
  late AppLogger logger;

  setUp(() {
    logger = AppLogger.memoryBacked();
    installLogger(logger);
  });

  tearDown(() => installLogger(AppLogger.consoleOnly()));

  bool logged(String message) =>
      logger.diagnosticLines.any((line) => line.contains(message));

  testWidgets('a detached text input is re-attached after the frame', (
    tester,
  ) async {
    final controls = _Controls();
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.callNode.requestFocus();
    await tester.pump();
    expect(key.currentState!.callNode.hasFocus, isTrue);

    key.currentState!.scheduleDomFocusRepair('test');
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(logged('text input lost DOM focus; re-attaching'), isTrue);
    expect(logged('text input reattach result'), isTrue);
    expect(
      key.currentState!.callNode.hasFocus,
      isTrue,
      reason: 'the repaired field keeps the Flutter focus',
    );
  });

  testWidgets('an attached text input is never torn down', (tester) async {
    final controls = _Controls(attached: true);
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.callNode.requestFocus();
    await tester.pump();

    key.currentState!.scheduleDomFocusRepair('test');
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(logged('text input lost DOM focus'), isFalse);
  });

  testWidgets('a paused run leaves the text input alone', (tester) async {
    final controls = _Controls(locked: true);
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.callNode.requestFocus();
    await tester.pump();

    key.currentState!.scheduleDomFocusRepair('test');
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(logged('text input lost DOM focus'), isFalse);
  });

  testWidgets('a repair without a focused field steals nothing', (
    tester,
  ) async {
    final controls = _Controls();
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.scheduleDomFocusRepair('test');
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(logged('text input lost DOM focus'), isFalse);
    expect(key.currentState!.callNode.hasFocus, isFalse);
  });

  testWidgets('focusing a slot verifies the input actually attached', (
    tester,
  ) async {
    final controls = _Controls();
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.focusField(QsoFieldSlot.exchange, 'test');
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }

    expect(logged('text input not attached after focus'), isTrue);
    expect(key.currentState!.exchangeNode.hasFocus, isTrue);
    expect(key.currentState!.activeField, QsoFieldSlot.exchange);
  });

  testWidgets('invalidating focus during reattach aborts the re-focus', (
    tester,
  ) async {
    final controls = _Controls();
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.callNode.requestFocus();
    await tester.pump();
    key.currentState!.scheduleDomFocusRepair('test');
    await tester.pump();
    key.currentState!.invalidatePendingFocus();
    await tester.pump();
    await tester.pump();

    expect(key.currentState!.callNode.hasFocus, isFalse);
  });

  testWidgets('an external focus move during reattach cancels re-focus', (
    tester,
  ) async {
    final controls = _Controls();
    final key = GlobalKey<_FocusHostState>();
    await tester.pumpWidget(_FocusHost(key: key, controls: controls));

    key.currentState!.callNode.requestFocus();
    await tester.pump();
    key.currentState!.scheduleDomFocusRepair('test');
    await tester.pump();
    key.currentState!.externalNode.requestFocus();
    await tester.pump();
    await tester.pump();

    expect(key.currentState!.externalNode.hasFocus, isTrue);
    expect(key.currentState!.callNode.hasFocus, isFalse);
  });
}
