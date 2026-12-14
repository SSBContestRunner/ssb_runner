import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart' show AsyncAction;

/// Audio engine, monitor and exit deinit.
@immutable
class AppMediaBootstrap {
  const new({
    this.engine = const AppAudioBootstrap(),
    this.monitor = const AppAudioMonitorBootstrap(),
  });

  final AppAudioBootstrap engine;
  final AppAudioMonitorBootstrap monitor;
}

/// The audio engine lifecycle.
@immutable
class AppAudioBootstrap {
  const new({
    this.createAudioLoader = AudioLoader.new,
    this.createAudioPlayer = _createAudioPlayer,
    this.initAudio = ensureAudioInitialized,
    this.deinitAudio = deinitializeAudioForExit,
  });

  final AudioLoader Function() createAudioLoader;
  final AudioPlayer Function() createAudioPlayer;
  final Future<bool> Function() initAudio;
  final AsyncAction deinitAudio;
}

/// The resident output monitor and whether boot starts the engine.
@immutable
class AppAudioMonitorBootstrap {
  const new({
    this.startsAudioDuringBoot = _startsAudioDuringBoot,
    this.startAudioMonitor = _startAudioMonitor,
    this.stopAudioMonitor = _stopAudioMonitor,
    this.disposeAudioMonitor = _disposeAudioMonitor,
  });

  /// Whether the engine starts during boot instead of on the first gesture.
  final bool Function() startsAudioDuringBoot;

  final void Function() startAudioMonitor;
  final void Function() stopAudioMonitor;
  final void Function() disposeAudioMonitor;
}

AudioPlayer _createAudioPlayer() => AudioPlayer(
  bed: AudioBedSetup(
    prewarmer: noiseBedPrewarmer,
    // Share the prewarmer's renderer so the whole page keeps exactly one
    // long-lived noise bed worker.
    renderer: noiseBedPrewarmer.renderer,
    gateFirstSegmentOnBed: PlatformCapabilities.isWeb,
  ),
);

/// The platform exposes the boot policy as a getter, so the constructor needs
/// a function wrapper.
bool _startsAudioDuringBoot() => initializesAudioAtStartup;

/// Default monitor hooks; the field names shadow the platform functions.
void _startAudioMonitor() => startAudioMonitor();

void _stopAudioMonitor() => stopAudioMonitor();

void _disposeAudioMonitor() => disposeAudioMonitor();
