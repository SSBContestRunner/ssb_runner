import 'package:ssb_runner/settings/app_settings.dart';

/// Returns true when the first-launch setup dialog should open on startup.
///
/// Existing users who upgraded with both callsign and a positive duration
/// already saved skip the dialog silently without needing the flag written.
bool shouldShowFirstLaunchSetup(AppSettings settings) {
  if (settings.firstLaunchSetupDismissed) return false;
  if (settings.stationCallsign.trim().isNotEmpty &&
      settings.contestDuration > 0) {
    return false;
  }
  return true;
}
