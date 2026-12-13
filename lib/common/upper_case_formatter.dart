import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Uppercases text only after the IME has committed it.
///
/// Flutter applies input formatters to uncommitted composing text as well
/// (see `EditableText._formatAndSetValue`). Rebuilding the value while
/// [TextEditingValue.composing] is active makes the platform IME believe the
/// composition has ended, so on Windows a Chinese/Japanese IME commits the raw
/// phonetic letters instead of a candidate character (typing pinyin spills a
/// string of stray letters into the field). Leaving text under composition
/// untouched keeps the input method working; the conversion happens once the
/// composing range collapses.
///
/// Text outside an open composition range is already committed, so it is
/// uppercased even while the IME is still composing: otherwise a committed
/// prefix stays lowercase when the next composition starts right after it.
class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.composing.isCollapsed) {
      return _uppercaseAll(newValue);
    }
    if (!newValue.isComposingRangeValid) {
      return newValue;
    }

    final text = newValue.text;
    final composing = newValue.composing;
    final normalized =
        text.substring(0, composing.start).toUpperCase() +
        text.substring(composing.start, composing.end) +
        text.substring(composing.end).toUpperCase();
    // Uppercasing can change the length for non-ASCII characters, which would
    // invalidate the composing range and the caret. Such input is left alone.
    if (normalized == text || normalized.length != text.length) {
      return newValue;
    }
    return newValue.copyWith(text: normalized);
  }

  TextEditingValue _uppercaseAll(TextEditingValue value) {
    final upperCased = value.text.toUpperCase();
    if (upperCased == value.text) {
      return value;
    }
    return value.copyWith(text: upperCased);
  }
}

/// Uppercases [controller] when a field loses focus and clears a composing
/// range the input method left behind.
///
/// Web builds can lose focus while a composition is still open (a click on a
/// button during a touch-keyboard composition, for example). No further
/// editing update arrives for that case, so the formatter never sees the
/// committed text; normalizing at the focus boundary keeps the field and the
/// stored value uppercase.
///
/// Returns the committed text when anything changed, `null` when the value was
/// already normalized. Callers forward the returned text to their own
/// `onChanged` handler, because assigning [TextEditingController.value] does
/// not trigger it.
String? uppercaseFieldOnBlur(TextEditingController controller) {
  final value = controller.value;
  final upperCased = value.text.toUpperCase();
  if (upperCased == value.text && value.composing.isCollapsed) {
    return null;
  }

  controller.value = TextEditingValue(
    text: upperCased,
    selection: _clampSelection(value.selection, upperCased.length),
  );
  return upperCased;
}

TextSelection _clampSelection(TextSelection selection, int length) {
  if (selection.isValid && selection.end <= length) {
    return selection;
  }
  final base = selection.baseOffset > length ? length : selection.baseOffset;
  final extent = selection.extentOffset > length
      ? length
      : selection.extentOffset;
  return selection.copyWith(baseOffset: base, extentOffset: extent);
}
