import 'package:ssb_runner/platform/audio/audio_bootstrap_web.dart';
import 'package:ssb_runner/platform/audio/web/web_audio_monitor.dart';
import 'package:ssb_runner/platform/audio/web/web_audio_signals.dart';

/// Resident web monitor, created on first use and shared for the process
/// lifetime (design §5.1).
WebAudioMonitor? _monitor;

WebAudioMonitor _sharedMonitor() => _monitor ??= WebAudioMonitor(
  initState: audioInitState,
  engineInitialized: webAudioEngineInitialized,
  deviceState: webAudioDeviceState,
  audioContextState: webAudioContextState,
  isVisible: webAudioPageVisible,
  visibilityChanges: webAudioVisibilityChanges(),
  retryInitialization: retryAudioInitialized,
);

/// The monitor shared with the web badge and toaster widgets.
WebAudioMonitor sharedWebAudioMonitor() => _sharedMonitor();

void startAudioMonitor() => _sharedMonitor().start();

void stopAudioMonitor() => _monitor?.stop();

void disposeAudioMonitor() {
  _monitor?.dispose();
  _monitor = null;
}
