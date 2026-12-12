import 'dart:async';

import 'package:material_ui/material_ui.dart' show Size;
import 'package:nativeapi/nativeapi.dart' as na;
import 'package:window_manager/window_manager.dart';

/// Hand-written [Window] stand-in for the desktop window seams.
///
/// [Window] is a concrete nativeapi class with dozens of FFI members that the
/// app never touches, so this fake overrides only the members the production
/// code reads or writes and lets `noSuchMethod` cover the rest. Every member
/// the app does touch records the call in [calls], [opacityWrites],
/// [contentSizeWrites] or [minimumSizeWrites] so a test can assert what the
/// production code asked the window manager to do.
class FakeWindow implements Window {
  new({
    na.Size? frameSize,
    na.Size? contentSize,
    na.Size? minimumSize,
    this.occlusionState = WindowOcclusionState.unknown,
    this.minimized = false,
    this.maximized = false,
    this.fullScreen = false,
  }) : _frameSize = frameSize ?? const na.Size(width: 1124, height: 811),
       _contentSize = contentSize ?? const na.Size(width: 1108, height: 772),
       _minimumSize = minimumSize ?? const na.Size(width: 0, height: 0);

  /// Names of members that throw [StateError] instead of answering.
  ///
  /// Lets a test drive the `catch` branches of the production callers; the
  /// names are the ones used in [_check].
  final Set<String> throwing = <String>{};

  /// Names of the void members that were called, in call order.
  final List<String> calls = <String>[];

  /// Values assigned to [opacity], in assignment order.
  final List<double> opacityWrites = <double>[];

  /// Values assigned to [contentSize] as material sizes, in order.
  final List<Size> contentSizeWrites = <Size>[];

  /// Values assigned to [minimumSize] as material sizes, in order.
  final List<Size> minimumSizeWrites = <Size>[];

  /// The last value assigned to [isResizable], or null when never written.
  bool? resizable;

  /// Listener ids handed back by [addListener] that [removeListener] dropped.
  final List<int> removedListenerIds = <int>[];

  bool minimized;
  bool maximized;
  bool fullScreen;

  @override
  WindowOcclusionState occlusionState;

  final na.Size _frameSize;
  na.Size _contentSize;
  na.Size _minimumSize;
  int _nextListenerId = 1;

  final Map<int, FutureOr<void> Function(WindowEvent)> _listeners =
      <int, FutureOr<void> Function(WindowEvent)>{};

  /// The frame size as a material [Size].
  Size get frame => _frameSize.toSize();

  /// The content size as a material [Size].
  Size get content => _contentSize.toSize();

  /// The minimum frame size as a material [Size].
  Size get minimum => _minimumSize.toSize();

  /// How many listeners are currently registered.
  int get listenerCount => _listeners.length;

  /// Simulates a user resize: moves the content size, then emits
  /// [WindowResizedEvent] the way the native layer does.
  void resizeTo(Size size) {
    _contentSize = size.toNative();
    emitResized(size);
  }

  /// Delivers [event] to every registered listener.
  void emitEvent(WindowEvent event) {
    for (final listener in List<FutureOr<void> Function(WindowEvent)>.of(
      _listeners.values,
    )) {
      final result = listener(event);
      if (result is Future<void>) {
        unawaited(result);
      }
    }
  }

  /// Delivers a [WindowResizedEvent] carrying [size].
  void emitResized(Size size) =>
      emitEvent(WindowResizedEvent(windowId: 1, newSize: size.toNative()));

  /// Delivers a [WindowMinimizedEvent].
  void emitMinimized() => emitEvent(const WindowMinimizedEvent(windowId: 1));

  /// Delivers a [WindowRestoredEvent].
  void emitRestored() => emitEvent(const WindowRestoredEvent(windowId: 1));

  /// Delivers a [WindowOcclusionChangedEvent] carrying [state].
  void emitOcclusionChanged(WindowOcclusionState state) => emitEvent(
    WindowOcclusionChangedEvent(windowId: 1, occlusionState: state),
  );

  /// Delivers a [WindowFocusedEvent], i.e. an event neither seam reacts to.
  void emitFocused() => emitEvent(const WindowFocusedEvent(windowId: 1));

  @override
  na.Size get size {
    _check('size');
    return _frameSize;
  }

  @override
  na.Size get contentSize {
    _check('contentSize');
    return _contentSize;
  }

  @override
  set contentSize(na.Size value) {
    _check('contentSize');
    contentSizeWrites.add(value.toSize());
    _contentSize = value;
  }

  @override
  na.Size get minimumSize {
    _check('minimumSize');
    return _minimumSize;
  }

  @override
  set minimumSize(na.Size value) {
    _check('minimumSize');
    minimumSizeWrites.add(value.toSize());
    _minimumSize = value;
  }

  double _opacity = 1;

  @override
  double get opacity => _opacity;

  @override
  set opacity(double value) {
    _check('opacity');
    opacityWrites.add(value);
    _opacity = value;
  }

  @override
  bool get isResizable => resizable ?? true;

  @override
  set isResizable(bool value) {
    _check('isResizable');
    resizable = value;
  }

  @override
  bool get isMinimized {
    _check('isMinimized');
    return minimized;
  }

  @override
  bool get isMaximized {
    _check('isMaximized');
    return maximized;
  }

  @override
  bool get isFullScreen {
    _check('isFullScreen');
    return fullScreen;
  }

  @override
  void center() {
    _check('center');
    calls.add('center');
  }

  @override
  void show() {
    _check('show');
    calls.add('show');
  }

  @override
  void focus() {
    _check('focus');
    calls.add('focus');
  }

  @override
  void restore() {
    _check('restore');
    calls.add('restore');
    minimized = false;
  }

  @override
  bool close() {
    _check('close');
    calls.add('close');
    return true;
  }

  @override
  ListenerId addListener(FutureOr<void> Function(WindowEvent) callback) {
    _check('addListener');
    final id = _nextListenerId++;
    _listeners[id] = callback;
    return id;
  }

  @override
  bool removeListener(ListenerId listenerId) {
    _check('removeListener');
    removedListenerIds.add(listenerId);
    return _listeners.remove(listenerId) != null;
  }

  void _check(String member) {
    if (throwing.contains(member)) {
      throw StateError('FakeWindow.$member is unavailable');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw UnsupportedError(
      'FakeWindow does not implement ${invocation.memberName}',
    );
  }
}
