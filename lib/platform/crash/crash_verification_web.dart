import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:web/web.dart' as web;

part 'crash_verification_web_widget.dart';

/// Public Cloudflare Turnstile sitekey injected at web build time via
/// `--dart-define=TURNSTILE_SITE_KEY=...`.
///
/// Empty in purely static or local builds without Turnstile configured.
const String _turnstileSiteKey = String.fromEnvironment('TURNSTILE_SITE_KEY');

const String _turnstileAction = 'crash_report';
const String _turnstileScriptId = 'ssb-turnstile-api-script';
const String _turnstileScriptUrl =
    'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
const Duration _scriptLoadTimeout = Duration(seconds: 15);
const double _widgetWidth = 300;
const double _widgetHeight = 65;

int _nextViewId = 0;
Future<void>? _scriptLoadFuture;

/// Whether web crash submissions must complete a Turnstile challenge first.
bool get crashVerificationRequired => _turnstileSiteKey.isNotEmpty;

JSObject? _turnstileApi() {
  return (web.window as JSObject).getProperty<JSObject?>('turnstile'.toJS);
}

/// Loads the Turnstile API once per page.
///
/// Concurrent callers share the in-flight future; a failed load is forgotten so
/// the retry button can start a fresh attempt.
Future<void> _ensureTurnstileScriptLoaded() {
  if (_turnstileApi() != null) {
    return Future<void>.value();
  }
  final existing = _scriptLoadFuture;
  if (existing != null) {
    return existing;
  }

  final completer = Completer<void>();
  _scriptLoadFuture = completer.future;

  // Remove any stale failed script tag before injecting a fresh one.
  web.document.getElementById(_turnstileScriptId)?.remove();

  return _ScriptLoad(completer, _createScriptElement()).start();
}

web.HTMLScriptElement _createScriptElement() {
  return web.document.createElement('script') as web.HTMLScriptElement
    ..id = _turnstileScriptId
    ..src = _turnstileScriptUrl
    ..async = true
    ..defer = true;
}

/// One in-flight script load: completes on `load`, fails on `error` or on the
/// [_scriptLoadTimeout] bound.
class _ScriptLoad {
  new(this._completer, this._script);

  final Completer<void> _completer;
  final web.HTMLScriptElement _script;
  Timer? _timer;

  Future<void> start() {
    _script
      ..addEventListener('load', ((web.Event _) => _finishSuccess()).toJS)
      ..addEventListener(
        'error',
        ((web.Event _) => _finishError(
          StateError('Failed to load Turnstile script'),
        )).toJS,
      );

    _timer = Timer(_scriptLoadTimeout, () {
      _finishError(TimeoutException('Timed out loading Turnstile script'));
    });

    final parent = web.document.head ?? web.document.documentElement;
    if (parent == null) {
      _finishError(StateError('Document has no head element'));
    } else {
      parent.append(_script);
    }

    return _completer.future;
  }

  void _finishSuccess() {
    _timer?.cancel();
    if (_completer.isCompleted) {
      return;
    }
    if (_turnstileApi() == null) {
      _scriptLoadFuture = null;
      _completer.completeError(
        StateError('Turnstile script loaded without window.turnstile'),
      );
      return;
    }
    _completer.complete();
  }

  void _finishError(Object error) {
    _timer?.cancel();
    _scriptLoadFuture = null;
    _script.remove();
    if (_completer.isCompleted) {
      return;
    }
    _completer.completeError(error);
  }
}

String _turnstileLanguage(Locale locale) {
  final lang = locale.languageCode.toLowerCase();
  if (lang == 'ja') {
    return 'ja';
  }
  if (lang == 'zh') {
    return _turnstileChineseLanguage(locale);
  }
  return 'en';
}

String _turnstileChineseLanguage(Locale locale) {
  final script = locale.scriptCode?.toLowerCase();
  final country = locale.countryCode?.toLowerCase();
  if (script == 'hant' ||
      country == 'tw' ||
      country == 'hk' ||
      country == 'mo') {
    return 'zh-tw';
  }
  return 'zh-cn';
}
