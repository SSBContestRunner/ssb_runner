import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/settings/first_launch_setup.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/main_page/first_launch_setup_dialog.dart';

/// Opens the first-launch setup dialog when the saved setup is incomplete.
///
/// Returns whether the dialog was opened, so the caller can keep it to one
/// prompt per page lifetime.
bool openFirstLaunchSetupIfIncomplete(BuildContext context, WidgetRef ref) {
  final settings = ref.read(appSettingsProvider);
  if (!shouldShowFirstLaunchSetup(settings)) {
    return false;
  }
  unawaited(showFirstLaunchSetupDialog(context, settings: settings));
  return true;
}
