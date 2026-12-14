part of 'crash_verification_web.dart';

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
    _container = _createContainer();
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int _) => _container,
    );
  }

  web.HTMLDivElement _createContainer() {
    return web.document.createElement('div') as web.HTMLDivElement
      ..style.width = '${_widgetWidth.toInt()}px'
      ..style.height = '${_widgetHeight.toInt()}px'
      ..style.display = 'flex'
      ..style.alignItems = 'center'
      ..style.justifyContent = 'center';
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

    _clearError();
    final locale = Localizations.localeOf(context);
    final brightness = Theme.of(context).brightness;

    if (!await _loadScript()) {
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
    _render(api, _mountOptions(locale: locale, brightness: brightness));
  }

  /// Loads the Turnstile script, reporting a failure on the widget.
  Future<bool> _loadScript() async {
    try {
      await _ensureTurnstileScriptLoaded();
      return true;
    } on Object catch (error, stackTrace) {
      log.warn(
        'turnstile script load failed',
        tag: 'crash',
        error: CaughtError(error, stackTrace),
      );
      _reportFailure();
      return false;
    }
  }

  void _render(JSObject api, JSObject options) {
    try {
      _widgetId = api.callMethod<JSAny?>('render'.toJS, _container, options);
    } on Object catch (error, stackTrace) {
      log.warn(
        'turnstile render failed',
        tag: 'crash',
        error: CaughtError(error, stackTrace),
      );
      _reportFailure();
    }
  }

  JSObject _mountOptions({
    required Locale locale,
    required Brightness brightness,
  }) {
    return JSObject()
      ..setProperty('sitekey'.toJS, _turnstileSiteKey.toJS)
      ..setProperty('action'.toJS, _turnstileAction.toJS)
      ..setProperty(
        'theme'.toJS,
        (brightness == Brightness.dark ? 'dark' : 'light').toJS,
      )
      ..setProperty('language'.toJS, _turnstileLanguage(locale).toJS)
      ..setProperty('size'.toJS, 'normal'.toJS)
      ..setProperty('callback'.toJS, _onToken.toJS)
      ..setProperty('expired-callback'.toJS, _onTokenExpired.toJS)
      ..setProperty('timeout-callback'.toJS, _onTokenExpired.toJS)
      ..setProperty('error-callback'.toJS, _onChallengeError.toJS);
  }

  void _onToken(JSString token) {
    if (_disposed || !mounted) {
      return;
    }
    _clearError();
    widget.onTokenChanged(token.toDart);
  }

  void _onTokenExpired() {
    if (_disposed || !mounted) {
      return;
    }
    widget.onTokenChanged(null);
    _resetWidget();
  }

  void _onChallengeError(JSAny? code) {
    log.warn(
      'turnstile challenge error',
      tag: 'crash',
      fields: <String, Object?>{'code': code?.toString()},
    );
    _reportFailure();
  }

  void _clearError() {
    if (_hasError) {
      setState(() => _hasError = false);
    }
  }

  void _reportFailure() {
    if (_disposed || !mounted) {
      return;
    }
    widget.onTokenChanged(null);
    setState(() => _hasError = true);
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
        if (_hasError) ..._buildErrorHint(),
      ],
    );
  }

  List<Widget> _buildErrorHint() {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return <Widget>[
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
    ];
  }
}
