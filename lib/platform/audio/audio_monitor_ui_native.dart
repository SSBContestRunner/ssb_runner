import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/platform/window/window_visibility.dart';

/// Resident monitor, created on first use and shared for the process lifetime.
AudioOutputMonitor? _monitor;

@visibleForTesting
AudioOutputMonitor Function()? debugMonitorFactory;

@visibleForTesting
void resetAudioMonitorUiForTesting() {
  _monitor?.dispose();
  _monitor = null;
  debugMonitorFactory = null;
}

AudioOutputMonitor _defaultMonitor() =>
    AudioOutputMonitor(visibilityFactory: WindowManagerVisibility.attach);

AudioOutputMonitor _sharedMonitor() =>
    _monitor ??= (debugMonitorFactory ?? _defaultMonitor)();

/// The resident monitor, or null when the platform has none.
///
/// Native builds read CoreAudio/WASAPI/pactl; the browser returns null because
/// its monitor is web-specific.
AudioOutputMonitor? resolveAudioOutputMonitor() => _sharedMonitor();

void startAudioMonitor() => _sharedMonitor().start();

void stopAudioMonitor() => _monitor?.stop();

void disposeAudioMonitor() {
  _monitor?.dispose();
  _monitor = null;
}
