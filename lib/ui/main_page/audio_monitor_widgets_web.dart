import 'package:flutter_riverpod/flutter_riverpod.dart' show WidgetRef;
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui_web.dart';
import 'package:ssb_runner/platform/audio/web/web_audio_alert_toaster.dart';
import 'package:ssb_runner/platform/audio/web/web_audio_status_badge.dart';

Widget buildAudioStatusBadge() =>
    WebAudioStatusBadge(source: sharedWebAudioMonitor());

Widget buildAudioAlertToaster() =>
    WebAudioAlertToaster(source: sharedWebAudioMonitor());

/// A browser cannot guarantee audibility even when the context is running, so
/// the run pre-flight stays non-blocking (design §4.3).
Future<bool> confirmRunAudioPreflight(
  BuildContext context,
  WidgetRef ref,
) async {
  return true;
}
