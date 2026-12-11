import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet.dart' deferred as sheet;

/// Web implementation: the settings drawer is downloaded on demand.
void showSettingsSheet(
  BuildContext context, {
  SettingsTab initialTab = SettingsTab.contestStation,
  String? focusFieldKey,
}) {
  unawaited(
    _open(context, initialTab: initialTab, focusFieldKey: focusFieldKey),
  );
}

Future<void> _open(
  BuildContext context, {
  required SettingsTab initialTab,
  String? focusFieldKey,
}) async {
  try {
    await sheet.loadLibrary();
  } on Object catch (error, stackTrace) {
    log.error(
      'settings sheet failed to load',
      tag: 'ui',
      error: error,
      stackTrace: stackTrace,
    );
    return;
  }

  if (!context.mounted) {
    return;
  }
  await sheet.showSettingsSheet(
    context,
    initialTab: initialTab,
    focusFieldKey: focusFieldKey,
  );
}

/// Warms the deferred part after the first frame, so the first open is instant.
Future<void> prefetchSettingsSheet() async {
  try {
    await sheet.loadLibrary();
  } on Object catch (error, stackTrace) {
    log.warn(
      'settings sheet prefetch failed',
      tag: 'ui',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
