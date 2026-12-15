import 'dart:async';

import 'package:flutter/services.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Ports the keyboard drives: the operation queue, the input fields, the window
/// lifecycle and the bindings in force.
class ContestKeyboardPorts {
  new({
    required this.operations,
    required this.input,
    required this.lifecycle,
    required this.appSettings,
  });

  final ContestOperationEventHandler operations;
  final ContestInputHandler input;
  final AppLifecyclePort lifecycle;
  final AppSettings appSettings;
}

/// Keyboard routing of one run: holds the held-key latch, gates every shortcut
/// while the run is paused and publishes the shortcuts that did nothing.
class ContestRunKeyboard {
  new({required this.ports, required this.isPaused});

  final ContestKeyboardPorts ports;
  final bool Function() isPaused;

  late final KeyEventHandler _handler = KeyEventHandler(
    bindings: ports.appSettings.functionKeyBindings,
    isPaused: isPaused,
  );

  /// Operation events that were recognised but had nothing to do in the
  /// current phase. The console shows a short hint for them so a dead key
  /// press never looks like a broken keyboard or input method.
  final StreamController<OperationEvent> _ignoredShortcuts =
      StreamController<OperationEvent>.broadcast();

  Stream<OperationEvent> get ignoredShortcuts => _ignoredShortcuts.stream;

  /// Starts receiving window lifecycle callbacks.
  void attach() => ports.lifecycle.attach(onPhase: _onPhase, onKey: _onKey);

  bool _onKey(KeyEvent event) => _handler.onKeyEvent(event);

  /// Routes keys into the operation queue once the state machine exists.
  void listen() {
    _handler.operationEventStream.listen((event) async {
      final handled = await ports.operations.handleOperationEvent(event);
      if (!handled && !_ignoredShortcuts.isClosed) {
        _ignoredShortcuts.add(event);
      }
    });
    _handler.inputAreaEventStream.listen((event) {
      ports.input.onSwitchCallsignAndExchange();
    });
  }

  /// A key released while the window is inactive never reaches this run, so
  /// the held-function-key latch is dropped instead of going stale.
  void _onPhase(AppLifecyclePhase phase) {
    log.debug(
      'app lifecycle',
      tag: 'contest',
      fields: {'state': phase.name, 'paused': isPaused()},
    );
    if (phase != AppLifecyclePhase.resumed) {
      _handler.resetPressedKeys();
    }
  }

  /// Detaches from the window and closes the hint stream.
  void dispose() {
    ports.lifecycle.detach();
    unawaited(_ignoredShortcuts.close());
  }
}
