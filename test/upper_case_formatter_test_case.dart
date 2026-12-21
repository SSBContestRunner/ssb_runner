import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';

void main() {
  final formatter = UpperCaseTextFormatter();

  test('does not touch text while the IME is composing', () {
    // "ni" is uncommitted pinyin: composing covers the whole text. Rewriting
    // the value here would make the IME commit the letters instead of a
    // candidate character, which is what leaked "a bunch of letters" into the
    // field on Windows.
    const composing = TextEditingValue(
      text: 'ni',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 0, end: 2),
    );

    final result = formatter.formatEditUpdate(
      TextEditingValue.empty,
      composing,
    );

    expect(result, composing);
    expect(result.composing, const TextRange(start: 0, end: 2));
  });

  test('uppercases committed text outside an open composition', () {
    // The first segment is already committed while the IME composes "ni":
    // UI Events sends `input` for it before `compositionupdate`.
    const partiallyComposed = TextEditingValue(
      text: 'bg5xyni',
      selection: TextSelection.collapsed(offset: 7),
      composing: TextRange(start: 5, end: 7),
    );

    final result = formatter.formatEditUpdate(
      TextEditingValue.empty,
      partiallyComposed,
    );

    expect(result.text, 'BG5XYni');
    expect(result.composing, const TextRange(start: 5, end: 7));
    expect(result.selection, const TextSelection.collapsed(offset: 7));
  });

  test('clears a leftover composition when the field loses focus', () {
    final controller = TextEditingController.fromValue(
      const TextEditingValue(
        text: 'bg5xyz',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      ),
    );

    expect(uppercaseFieldOnBlur(controller), 'BG5XYZ');
    expect(controller.value.text, 'BG5XYZ');
    expect(controller.value.composing, TextRange.empty);
    expect(controller.selection, const TextSelection.collapsed(offset: 6));
  });

  test('an already normalized field is untouched on blur', () {
    final controller = TextEditingController(text: 'BG5XYZ');

    expect(uppercaseFieldOnBlur(controller), isNull);
    expect(controller.value.composing, TextRange.empty);
  });

  test('uppercases committed text and keeps the selection', () {
    const committed = TextEditingValue(
      text: 'bd7abc',
      selection: TextSelection.collapsed(offset: 6),
    );

    final result = formatter.formatEditUpdate(
      TextEditingValue.empty,
      committed,
    );

    expect(result.text, 'BD7ABC');
    expect(result.selection, const TextSelection.collapsed(offset: 6));
    expect(result.composing.isCollapsed, isTrue);
  });
}
