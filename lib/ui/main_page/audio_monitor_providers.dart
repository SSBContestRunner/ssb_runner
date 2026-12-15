import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';

/// The resident native output monitor, or null when the platform has none.
///
/// This file is only reachable from the desktop audio widgets, so the web build
/// never compiles the `dart:io`-bound [AudioOutputMonitor].
final audioOutputMonitorProvider = Provider<AudioOutputMonitor?>(
  (ref) => resolveAudioOutputMonitor(),
);

/// Latest snapshot of the output monitor; [AudioMonitorSnapshot.initial] when
/// no monitor exists.
final audioMonitorSnapshotProvider =
    NotifierProvider<_AudioMonitorSnapshotNotifier, AudioMonitorSnapshot>(
      _AudioMonitorSnapshotNotifier.new,
    );

class _AudioMonitorSnapshotNotifier extends Notifier<AudioMonitorSnapshot> {
  @override
  AudioMonitorSnapshot build() {
    final monitor = ref.watch(audioOutputMonitorProvider);
    if (monitor == null) {
      return AudioMonitorSnapshot.initial;
    }

    void listener() {
      state = monitor.snapshot.value;
    }

    monitor.snapshot.addListener(listener);
    ref.onDispose(() => monitor.snapshot.removeListener(listener));
    return monitor.snapshot.value;
  }
}
