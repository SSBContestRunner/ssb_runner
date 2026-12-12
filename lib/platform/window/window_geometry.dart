import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:nativeapi/nativeapi.dart' show DisplayManager;
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:window_manager/window_manager.dart';

/// Layout acceptance baseline: the *content* area that keeps every screen
/// whole at 5 languages x textScale 1.0/1.3.
///
/// Width: the read-only RST cell is 1/9 of the QSO row. With the 10dp text
/// inset, 1084 shows 30.5dp of text, which is 1.1dp short of the 31.6dp `59`
/// needs at textScale 1.3; the three-digit sent exchange needs 47.1dp and gets
/// 46.1dp there. 1108 shows 32.9dp and 49.8dp, so both cells are whole at
/// every supported scale.
///
/// Height: with the single-row resume strip the session card does not scroll
/// in any of running / armed replay / paused / resuming at 5 languages x
/// textScale 1.0/1.3, measured at content 768 already; 772 keeps 4dp of
/// headroom. The wide layout is therefore the only form.
///
/// The native runners create the window with this same content size, so the
/// post-frame geometry calls are no-ops and the first frame is final.
const Size kMinWindowContentSize = Size(1108, 772);

/// Content size + platform non-client area = window frame size.
///
/// The chrome is measured at runtime (`window.size - window.contentSize`) so
/// no platform title-bar height is hard-coded.
Size minimumFrameFor(Size content, Size chrome) =>
    Size(content.width + chrome.width, content.height + chrome.height);

/// Raises a saved size to the minimum content area and caps it at the primary
/// display's work area.
Size clampWindowContentSize(Size saved, Size minimum, Size? workArea) {
  var width = max(saved.width, minimum.width);
  var height = max(saved.height, minimum.height);
  if (workArea != null) {
    width = min(width, workArea.width);
    height = min(height, workArea.height);
  }
  return Size(width, height);
}

/// Test seams around the native window and display managers.
///
/// Each override replaces exactly one native lookup, so a test can drive every
/// branch of the callers without a real window; when they are `null` the
/// production singletons are used, which keeps runtime behaviour unchanged.
@visibleForTesting
Window? Function()? debugGetCurrentWindow;

@visibleForTesting
List<Window> Function()? debugGetAllWindows;

@visibleForTesting
Size? Function()? debugPrimaryWorkArea;

/// Drops the overrides and the one-shot warning latch.
@visibleForTesting
void resetWindowGeometryForTesting() {
  debugGetCurrentWindow = null;
  debugGetAllWindows = null;
  debugPrimaryWorkArea = null;
  _windowManagerUnavailableLogged = false;
}

List<Window> _allWindows() {
  final override = debugGetAllWindows;
  return override != null ? override() : WindowManager.instance.getAll();
}

/// The primary display's usable area as a material [Size], or `null` when the
/// platform cannot report it.
Size? _primaryWorkArea() {
  final override = debugPrimaryWorkArea;
  if (override != null) return override();

  final workArea = DisplayManager.instance.getPrimary()?.workArea;
  if (workArea == null) return null;
  return Size(workArea.width, workArea.height);
}

/// The process's current window, without the `getAll()` fallback.
///
/// Used where guessing another top-level window would change what gets hidden,
/// revealed or closed; [debugGetCurrentWindow] is the test seam
/// (docs/design/test_coverage_95_design.md §3, Seam #5).
Window? resolveCurrentAppWindow() {
  final override = debugGetCurrentWindow;
  return override != null ? override() : WindowManager.instance.getCurrent();
}

/// Resolves the app's own window.
///
/// `getCurrent()` is based on `GetActiveWindow()` on Windows, which returns
/// null while the window has not been shown or activated. `getAll()` only
/// enumerates this process's top-level windows, so a single-window app has
/// exactly one candidate; anything else is not guessed.
///
/// Never throws. `window_manager` 0.7.1 reaches Windows through cnativeapi,
/// whose DLL fails to load as a whole on systems older than Windows 10 1607
/// (see docs/research/windows-10-rtm-cnativeapi-load-failure.md). Every call
/// then throws `ArgumentError`, and window features are optional: a missing
/// handle degrades the app instead of failing startup, so both callers get
/// `null` and the reason is logged once.
Window? resolveAppWindow() {
  try {
    final current = resolveCurrentAppWindow();
    if (current != null) return current;

    final all = _allWindows();
    if (all.length == 1) return all.first;

    log.warn(
      'window not resolved',
      tag: 'boot',
      fields: <String, Object?>{'candidates': all.length},
    );
    return null;
  } on Object catch (error, stackTrace) {
    if (!_windowManagerUnavailableLogged) {
      _windowManagerUnavailableLogged = true;
      log.warn(
        'window manager unavailable',
        tag: 'boot',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return null;
  }
}

/// Keeps a native window-manager failure to a single log record: resolution is
/// attempted from several places during startup.
bool _windowManagerUnavailableLogged = false;

/// Applies the minimum *content* size to [window].
///
/// Order matters:
/// 1. measure `frame - content` first, so the current DPI's non-client area is
///    used instead of a written-down macOS/Windows offset;
/// 2. write the content size before the frame minimum, otherwise Windows can
///    clamp the window to the old `WM_GETMINMAXINFO` minimum;
/// 3. center last, so a cross-DPI monitor move cannot precede the resize.
void applyWindowGeometry(Window window) {
  final frame = window.size.toSize();
  final content = window.contentSize.toSize();
  final chrome = Size(
    frame.width - content.width,
    frame.height - content.height,
  );

  window
    ..contentSize = kMinWindowContentSize.toNative()
    ..minimumSize = minimumFrameFor(kMinWindowContentSize, chrome).toNative()
    ..center();
}

/// Restores the saved content size once prefs are ready and tracks later user
/// resizes.
///
/// The saved value is read from [AppSettings], which is already backed by the
/// `prefs_ready` cache, so restoring adds no IO before the first frame. A value
/// that differs from the default costs exactly one post-reveal resize.
class WindowGeometryController {
  new({this.saveDebounce = const Duration(milliseconds: 500)});

  /// How long a user resize is coalesced before it is written to [AppSettings].
  final Duration saveDebounce;

  Window? _window;
  ListenerId? _listenerId;
  Timer? _saveDebounce;
  AppSettings? _settings;
  Size? _lastSaved;

  /// Called once prefs are ready: restores the saved content size, then starts
  /// tracking user resizes.
  ///
  /// Returns `false` when the window could not be resolved or configured, so
  /// the caller can report a degraded capability instead of failing startup.
  /// Window geometry is optional: without it the runner's own default size
  /// stays in place. [resolve] and [primaryWorkArea] are the test seams for a
  /// window manager or display manager that throws or reports nothing.
  bool attach(
    AppSettings settings, {
    Window? Function() resolve = resolveAppWindow,
    Size? Function()? primaryWorkArea,
  }) {
    _settings = settings;

    try {
      final window = resolve();
      if (window == null) return false;
      _window = window;

      final saved = settings.windowContentSize;
      if (saved != null) {
        final workArea = primaryWorkArea == null
            ? _primaryWorkArea()
            : primaryWorkArea();
        final target = clampWindowContentSize(
          saved,
          kMinWindowContentSize,
          workArea,
        );
        if (target != window.contentSize.toSize()) {
          window
            ..contentSize = target.toNative()
            ..center();
        }
        _lastSaved = target;
        log.info(
          'window size restored',
          tag: 'boot',
          fields: <String, Object?>{
            'saved': '${saved.width}x${saved.height}',
            'applied': '${target.width}x${target.height}',
          },
        );
      }

      _listenerId = window.addListener(_onWindowEvent);
      return true;
    } on Object catch (error, stackTrace) {
      log.warn(
        'window geometry unavailable',
        tag: 'boot',
        error: error,
        stackTrace: stackTrace,
      );
      _window = null;
      _listenerId = null;
      return false;
    }
  }

  void _onWindowEvent(WindowEvent event) {
    if (event is! WindowResizedEvent) return;
    final window = _window;
    if (window == null) return;
    // Maximized / full-screen / minimized sizes are not the size the operator
    // chose for the normal state.
    if (window.isMaximized || window.isFullScreen || window.isMinimized) {
      return;
    }

    _saveDebounce?.cancel();
    _saveDebounce = Timer(saveDebounce, _saveNow);
  }

  void _saveNow() {
    final window = _window;
    final settings = _settings;
    if (window == null || settings == null) return;
    if (window.isMaximized || window.isFullScreen || window.isMinimized) {
      return;
    }

    final size = window.contentSize.toSize();
    if (size.width < kMinWindowContentSize.width ||
        size.height < kMinWindowContentSize.height) {
      return;
    }
    if (size == _lastSaved) return;
    _lastSaved = size;
    settings.saveWindowContentSize(size);
  }

  /// Writes a still-debounced value before the app exits.
  void flush() {
    _saveDebounce?.cancel();
    _saveDebounce = null;
    _saveNow();
  }

  void dispose() {
    _saveDebounce?.cancel();
    final window = _window;
    final listenerId = _listenerId;
    if (window != null && listenerId != null) {
      window.removeListener(listenerId);
    }
    _listenerId = null;
    _window = null;
    _settings = null;
    _lastSaved = null;
  }
}
