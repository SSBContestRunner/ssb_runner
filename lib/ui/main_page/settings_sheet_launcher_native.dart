import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet.dart' as sheet;

/// Native implementation: the drawer is already in the bundle, so opening it
/// stays synchronous (the previous behaviour for desktop and widget tests).
void showSettingsSheet(
  BuildContext context, {
  SettingsTab initialTab = SettingsTab.contestStation,
  String? focusFieldKey,
}) {
  unawaited(
    sheet.showSettingsSheet(
      context,
      initialTab: initialTab,
      focusFieldKey: focusFieldKey,
    ),
  );
}

/// Nothing to prefetch off the web: deferred parts are a web-only concern.
Future<void> prefetchSettingsSheet() async {}
