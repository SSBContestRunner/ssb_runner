import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/platform/exit/exit_flow.dart' show AsyncAction;
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/platform/window/window_port.dart';

/// Window geometry, reveal and the test window-close hook.
@immutable
class AppWindowBootstrap {
  const new({
    this.createGeometry = WindowGeometryController.new,
    this.revealWindow = _revealWindow,
    this.scheduleTestWindowClose = _scheduleTestWindowClose,
  });

  final WindowGeometryController Function() createGeometry;
  final AsyncAction revealWindow;
  final void Function() scheduleTestWindowClose;
}

/// Default reveal; the field name shadows the platform function.
Future<void> _revealWindow() => revealWindow();

/// Default test hook; the field name shadows the platform function.
void _scheduleTestWindowClose() => scheduleTestWindowClose();
