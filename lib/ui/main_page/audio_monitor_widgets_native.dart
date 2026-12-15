import 'package:flutter_riverpod/flutter_riverpod.dart' show WidgetRef;
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/audio_alert_toaster.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/audio_preflight_dialog.dart';
import 'package:ssb_runner/ui/main_page/audio_status_badge.dart';

/// Topbar badge that only appears while the output cannot be heard.
Widget buildAudioStatusBadge() => const AudioStatusBadge();

/// Repeats a running session's audio problem as a non-modal toast.
Widget buildAudioAlertToaster() => const AudioAlertToaster();

/// Blocking pre-flight in front of RUN; true when the session may start.
Future<bool> confirmRunAudioPreflight(BuildContext context, WidgetRef ref) {
  final monitor = ref.read(audioOutputMonitorProvider);
  if (monitor == null) {
    return Future<bool>.syncValue(true);
  }
  return confirmAudioPreflight(
    context: context,
    monitor: monitor,
    lowVolumeWarningEnabled: ref
        .read(appSettingsProvider)
        .audioPreflightLowVolumeWarning,
    onDisableLowVolumeWarning: () {
      ref.read(settingsStateProvider.notifier).audioPreflightLowVolumeWarning =
          false;
    },
  );
}
