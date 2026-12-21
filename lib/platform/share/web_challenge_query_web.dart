import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ssb_runner/training/share_payload.dart';
import 'package:web/web.dart' as web;

/// Result of consuming `?challenge=` from the browser URL.
class WebChallengeQuery {
  const new({required this.present, this.payload, this.raw});

  static const WebChallengeQuery absent = WebChallengeQuery(present: false);

  final bool present;
  final SharePayload? payload;

  /// Original query text, preserved for read-only protocol diagnostics.
  final String? raw;
}

/// Reads `?challenge=v1:...` once at startup and removes it from the address
/// bar, so a refresh cannot re-arm the same challenge (design §6.3).
WebChallengeQuery takeWebChallengeQuery() {
  final uri = Uri.base;
  if (!uri.queryParameters.containsKey('challenge')) {
    return WebChallengeQuery.absent;
  }
  final raw = uri.queryParameters['challenge'] ?? '';

  final remaining = Map<String, String>.of(uri.queryParameters)
    ..remove('challenge');
  final next = uri.replace(
    queryParameters: remaining.isEmpty ? null : remaining,
  );
  web.window.history.replaceState(null, '', next.toString());

  if (raw.trim().isEmpty) {
    return const WebChallengeQuery(present: true);
  }
  return WebChallengeQuery(
    present: true,
    payload: SharePayload.tryExtract(raw),
    raw: raw,
  );
}

/// A new `#share=` fragment captured by the browser shell before Flutter starts.
class WebShareFragment {
  const new({this.raw, this.conflict = false});

  static const WebShareFragment absent = WebShareFragment();

  final String? raw;
  final bool conflict;

  bool get present => raw != null || conflict;
}

JSObject? get _host {
  final ssb = globalContext['__ssb'];
  if (ssb == null || ssb.isUndefinedOrNull) {
    return null;
  }
  final host = (ssb as JSObject)['singleInstance'];
  if (host == null || host.isUndefinedOrNull) {
    return null;
  }
  return host as JSObject;
}

/// Consumes the in-memory `#share=` fragment captured by `web/index.html`.
///
/// The browser keeps the original URL untouched until [confirmWebShareFragment]
/// runs after the Flutter preview accepted the raw token.
WebShareFragment takeWebShareFragment() {
  final host = _host;
  if (host == null) {
    return WebShareFragment.absent;
  }
  final conflict = host.callMethod<JSAny?>('entryConflict'.toJS);
  if (conflict != null &&
      conflict.isA<JSBoolean>() &&
      (conflict as JSBoolean).toDart) {
    return const WebShareFragment(conflict: true);
  }
  final raw = host.callMethod<JSAny?>('takeShareFragment'.toJS);
  if (raw != null && raw.isA<JSString>()) {
    return WebShareFragment(raw: (raw as JSString).toDart);
  }
  return WebShareFragment.absent;
}

/// Tells the browser shell the preview was accepted and the URL may be cleaned.
void confirmWebShareFragment() {
  _host?.callMethod<JSAny?>('confirmShareFragment'.toJS);
}
