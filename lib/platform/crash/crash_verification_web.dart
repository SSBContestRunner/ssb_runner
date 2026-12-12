import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:web/web.dart' as web;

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

  final script = web.document.createElement('script') as web.HTMLScriptElement
    ..id = _turnstileScriptId
    ..src = _turnstileScriptUrl
    ..async = true
    ..defer = true;

  Timer? timer;

  void finishSuccess() {
    timer?.cancel();
    if (!completer.isCompleted) {
      if (_turnstileApi() != null) {
        completer.complete();
      } else {
        _scriptLoadFuture = null;
        completer.completeError(
          StateError('Turnstile script loaded without window.turnstile'),
        );
      }
    }
  }

  void finishError(Object error) {
    timer?.cancel();
    _scriptLoadFuture = null;
    script.remove();
    if (!completer.isCompleted) {
      completer.completeError(error);
    }
  }

  script
    ..addEventListener('load', ((web.Event _) => finishSuccess()).toJS)
    ..addEventListener(
      'error',
      ((web.Event _) => finishError(
        StateError('Failed to load Turnstile script'),
      )).toJS,
    );

  timer = Timer(_scriptLoadTimeout, () {
    finishError(TimeoutException('Timed out loading Turnstile script'));
  });

  final parent = web.document.head ?? web.document.documentElement;
  if (parent == null) {
    finishError(StateError('Document has no head element'));
  } else {
    parent.append(script);
  }

  return completer.future;
}

String _turnstileLanguage(Locale locale) {
  final lang = locale.languageCode.toLowerCase();
  if (lang == 'ja') {
    return 'ja';
  }
  if (lang == 'zh') {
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
  return 'en';
}

/// Renders Cloudflare Turnstile on demand inside the web crash report page.
///
/// The Turnstile script is never loaded during normal app startup; it is only
/// requested when this widget mounts on an actual crash page.
class CrashVerificationWidget extends StatefulWidget {
  const new({required this.onTokenChanged, super.key});

  final ValueChanged<String?> onTokenChanged;

  @override
  State<CrashVerificationWidget> createState() =>
      _CrashVerificationWidgetState();
}

class _CrashVerificationWidgetState extends State<CrashVerificationWidget> {
  late final String _viewType;
  late final web.HTMLDivElement _container;

  JSAny? _widgetId;
  bool _platformViewReady = false;
  bool _hasError = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _viewType = 'ssb-turnstile-${_nextViewId++}';
    _container = web.document.createElement('div') as web.HTMLDivElement
      ..style.width = '${_widgetWidth.toInt()}px'
      ..style.height = '${_widgetHeight.toInt()}px'
      ..style.display = 'flex'
      ..style.alignItems = 'center'
      ..style.justifyContent = 'center';

    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int _) => _container,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _removeWidget();
    super.dispose();
  }

  void _removeWidget() {
    final widgetId = _widgetId;
    _widgetId = null;
    if (widgetId == null) {
      return;
    }
    try {
      _turnstileApi()?.callMethod<JSAny?>('remove'.toJS, widgetId);
    } on Object {
      // Ignore teardown errors when the document or Turnstile instance is gone.
    }
  }

  Future<void> _mountTurnstile() async {
    if (_disposed ||
        !mounted ||
        !_platformViewReady ||
        !crashVerificationRequired) {
      return;
    }

    if (_hasError) {
      setState(() => _hasError = false);
    }

    final brightness = Theme.of(context).brightness;
    final locale = Localizations.localeOf(context);

    try {
      await _ensureTurnstileScriptLoaded();
    } on Object catch (error, stackTrace) {
      log.warn(
        'turnstile script load failed',
        tag: 'crash',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_disposed && mounted) {
        widget.onTokenChanged(null);
        setState(() => _hasError = true);
      }
      return;
    }

    if (_disposed || !mounted) {
      return;
    }

    final api = _turnstileApi();
    if (api == null) {
      widget.onTokenChanged(null);
      setState(() => _hasError = true);
      return;
    }

    _removeWidget();
    _container.textContent = '';

    final options = JSObject()
      ..setProperty('sitekey'.toJS, _turnstileSiteKey.toJS)
      ..setProperty('action'.toJS, _turnstileAction.toJS)
      ..setProperty(
        'theme'.toJS,
        (brightness == Brightness.dark ? 'dark' : 'light').toJS,
      )
      ..setProperty('language'.toJS, _turnstileLanguage(locale).toJS)
      ..setProperty('size'.toJS, 'normal'.toJS)
      ..setProperty(
        'callback'.toJS,
        ((JSString token) {
          if (_disposed || !mounted) return;
          if (_hasError) {
            setState(() => _hasError = false);
          }
          widget.onTokenChanged(token.toDart);
        }).toJS,
      )
      ..setProperty(
        'expired-callback'.toJS,
        (() {
          if (_disposed || !mounted) return;
          widget.onTokenChanged(null);
          _resetWidget();
        }).toJS,
      )
      ..setProperty(
        'timeout-callback'.toJS,
        (() {
          if (_disposed || !mounted) return;
          widget.onTokenChanged(null);
          _resetWidget();
        }).toJS,
      )
      ..setProperty(
        'error-callback'.toJS,
        ((JSAny? code) {
          log.warn(
            'turnstile challenge error',
            tag: 'crash',
            fields: <String, Object?>{'code': code?.toString()},
          );
          if (_disposed || !mounted) return;
          widget.onTokenChanged(null);
          setState(() => _hasError = true);
        }).toJS,
      );

    try {
      _widgetId = api.callMethod<JSAny?>('render'.toJS, _container, options);
    } on Object catch (error, stackTrace) {
      log.warn(
        'turnstile render failed',
        tag: 'crash',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_disposed && mounted) {
        widget.onTokenChanged(null);
        setState(() => _hasError = true);
      }
    }
  }

  void _resetWidget() {
    final widgetId = _widgetId;
    final api = _turnstileApi();
    if (widgetId != null && api != null) {
      try {
        api.callMethod<JSAny?>('reset'.toJS, widgetId);
        return;
      } on Object {
        // Fall through to full re-mount if reset fails.
      }
    }
    unawaited(_mountTurnstile());
  }

  void _retry() {
    widget.onTokenChanged(null);
    if (_widgetId != null && _turnstileApi() != null) {
      setState(() => _hasError = false);
      _resetWidget();
    } else {
      unawaited(_mountTurnstile());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!crashVerificationRequired) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: _widgetWidth,
          height: _widgetHeight,
          child: HtmlElementView(
            viewType: _viewType,
            onPlatformViewCreated: (_) {
              _platformViewReady = true;
              unawaited(_mountTurnstile());
            },
          ),
        ),
        if (_hasError) ...[
          const SizedBox(height: 8),
          Text(
            l10n.crashVerificationFailed,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(l10n.audioPreflightRetry),
          ),
        ],
      ],
    );
  }
}
