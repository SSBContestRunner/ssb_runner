import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_page/key_reference_dialog.dart'
    deferred as reference;

/// Web implementation: the keyboard reference is downloaded on demand.
void showKeyReferenceDialog(
  BuildContext context, {
  required AppSettings settings,
  required bool canCustomize,
}) {
  unawaited(_open(context, settings: settings, canCustomize: canCustomize));
}

Future<void> _open(
  BuildContext context, {
  required AppSettings settings,
  required bool canCustomize,
}) async {
  try {
    await reference.loadLibrary();
  } on Object catch (error, stackTrace) {
    log.error(
      'key reference dialog failed to load',
      tag: 'ui',
      error: error,
      stackTrace: stackTrace,
    );
    return;
  }

  if (!context.mounted) {
    return;
  }
  await reference.showKeyReferenceDialog(
    context,
    settings: settings,
    canCustomize: canCustomize,
  );
}

/// Warms the deferred part after the first frame.
Future<void> prefetchKeyReferenceDialog() async {
  try {
    await reference.loadLibrary();
  } on Object catch (error, stackTrace) {
    log.warn(
      'key reference prefetch failed',
      tag: 'ui',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
