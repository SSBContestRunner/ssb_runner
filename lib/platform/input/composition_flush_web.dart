import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The Flutter Web engine listens for `compositionend` on the hidden
/// `<input>`/`<textarea>` it creates inside `flt-text-editing-host`, clears its
/// own composition state there, and never calls `handleChange`. Chromium does
/// not send another `input` event once the input method commits, so the
/// framework keeps the last composing range and stops running the input
/// formatters: lowercase text stays lowercase in every callsign field.
///
/// Dispatching one synthetic `input` after the composition state is gone makes
/// the engine read an empty composing range. That value differs from its last
/// editing state, so it forwards it to the framework and the formatter chain
/// (uppercase, length, filter) runs again. Browsers that already send an
/// `input` event after `compositionend` are unaffected: the engine compares
/// editing states and short-circuits the duplicate.
///
/// Registered once from the app root; safe to call more than once.
void installWebCompositionFlush() {
  if (_compositionEndListener != null) {
    return;
  }

  _compositionEndListener = ((web.Event event) {
    final element = _editingElementOf(event);
    if (element == null) {
      return;
    }

    // The engine's handler sits on the element itself, so it has already run
    // before this bubbling listener. The microtask additionally keeps the
    // synthetic event out of the native event's own dispatch.
    scheduleMicrotask(() {
      if (!element.isConnected) {
        return;
      }
      element.dispatchEvent(web.Event('input'));
    });
  }).toJS;

  web.document.addEventListener('compositionend', _compositionEndListener);
}

/// The Flutter engine's own editing element, or `null` for any other target.
///
/// Only Flutter's own editing element is touched. Other inputs on the page
/// (for example a third-party widget) must keep their native behaviour.
web.Element? _editingElementOf(web.Event event) {
  final target = event.target;
  if (target == null) {
    return null;
  }
  if (!target.isA<web.HTMLInputElement>() &&
      !target.isA<web.HTMLTextAreaElement>()) {
    return null;
  }

  final element = target as web.Element;
  if (element.closest('flt-text-editing-host') == null) {
    return null;
  }
  return element;
}

JSFunction? _compositionEndListener;
