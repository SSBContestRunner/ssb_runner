import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_output_linux_probe.dart';
import 'package:ssb_runner/audio/audio_output_probe_api.dart';
import 'package:ssb_runner/logging/app_logger.dart';

export 'package:ssb_runner/audio/audio_output_linux_probe.dart';
export 'package:ssb_runner/audio/audio_output_probe_api.dart';

/// macOS / Windows: `MethodChannel` + `EventChannel` implemented by the runner.
///
/// Any platform failure (missing plugin, exception, malformed map) degrades to
/// `unknown` instead of an alert.
class PlatformChannelAudioOutputProbe implements AudioOutputProbe {
  static const MethodChannel _method = MethodChannel('ssb_runner/audio_output');
  static const EventChannel _event = EventChannel(
    'ssb_runner/audio_output/events',
  );

  Stream<void>? _events;

  @override
  bool get supportsEvents => true;

  @override
  Stream<void> get events =>
      _events ??= _event.receiveBroadcastStream().map((_) {});

  @override
  Future<AudioOutputStatus> read() async {
    try {
      final raw = await _method.invokeMapMethod<String, Object?>('read');
      return statusFromPlatformMap(raw);
    } on MissingPluginException {
      return AudioOutputStatus.unknown;
    } on PlatformException {
      return const AudioOutputStatus(source: AudioProbeSource.error);
    }
  }

  @override
  Future<void> dispose() async {}
}

/// Maps the native `read` reply onto [AudioOutputStatus].
///
/// Exposed for tests; every absent or mistyped field stays `null`.
AudioOutputStatus statusFromPlatformMap(
  Map<String, Object?>? raw, {
  bool? isMacOS,
}) {
  if (raw == null) return AudioOutputStatus.unknown;

  final volume = raw['volume'];
  final muted = raw['muted'];
  final hasDevice = raw['hasDevice'];
  final deviceName = raw['deviceName'];

  return AudioOutputStatus(
    device: AudioOutputDevice(
      hasDevice: hasDevice is bool ? hasDevice : null,
      deviceName: deviceName is String ? deviceName : null,
    ),
    volume: volume is num ? volume.toDouble().clamp(0.0, 1.0) : null,
    muted: muted is bool ? muted : null,
    source: (isMacOS ?? Platform.isMacOS)
        ? AudioProbeSource.coreAudio
        : AudioProbeSource.wasapi,
  );
}

/// Creates the probe for the current platform.
AudioOutputProbe createAudioOutputProbe({
  bool? isLinux,
  bool? isMacOS,
  bool? isWindows,
}) {
  if (isLinux ?? Platform.isLinux) return LinuxAudioOutputProbe();
  if ((isMacOS ?? Platform.isMacOS) || (isWindows ?? Platform.isWindows)) {
    return PlatformChannelAudioOutputProbe();
  }
  return const UnsupportedAudioOutputProbe();
}

/// Opens the platform's sound pane.
///
/// macOS goes through the native channel: a sandboxed release build cannot
/// spawn `open`, but `NSWorkspace` may open the settings URL. Windows and Linux
/// use the shell, and a failure on Linux (no `pavucontrol`) is harmless because
/// the dialog text is the remaining guidance (design §4.4.2).
Future<void> openSystemSoundSettings({
  bool? isMacOS,
  bool? isWindows,
  bool? isLinux,
  Future<Process> Function(
    String executable,
    List<String> arguments, {
    bool runInShell,
  })?
  startProcess,
}) async {
  final start = startProcess ?? Process.start;
  try {
    if (isMacOS ?? Platform.isMacOS) {
      await const MethodChannel('ssb_runner/audio_output')
          .invokeMethod<void>('openSoundSettings');
      return;
    }
    if (isWindows ?? Platform.isWindows) {
      await start('cmd', const [
        '/c',
        'start',
        '',
        'ms-settings:sound',
      ], runInShell: true);
      return;
    }
    if (isLinux ?? Platform.isLinux) {
      await start('pavucontrol', const []);
    }
  } on Object catch (error, stackTrace) {
    log.warn(
      'opening sound settings failed',
      tag: 'audio.monitor',
      error: CaughtError(error, stackTrace),
    );
  }
}

/// Reads the SoLoud engine and device state without ever throwing.
///
/// Only atomic queries: enumerating playback devices (`listPlaybackDevices()`)
/// is a synchronous FFI call that costs hundreds of microseconds and blocks the
/// UI isolate, so device existence comes from the platform probe instead
/// (design [`audio_output_probe_performance_design.md`] §6.3 A).
///
/// `getAudioDeviceState() == stopped` is normal: flutter_soloud parks the
/// output after 500 ms of silence (design §4.2.1), so only `uninitialized`
/// counts as a fault.
AudioEngineStatus readSoLoudEngineStatus({SoLoudClient? client}) {
  try {
    final soloud = client ?? const SoLoudClient.native();
    if (!soloud.isInitialized) {
      return const AudioEngineStatus(initialized: false);
    }

    return AudioEngineStatus(
      initialized: true,
      deviceUninitialized:
          soloud.getAudioDeviceState() == AudioDeviceState.uninitialized,
    );
  } on Object catch (_) {
    return AudioEngineStatus.unknown;
  }
}
