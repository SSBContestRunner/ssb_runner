import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_page/key_reference_dialog.dart'
    as reference;

/// Native implementation: the dialog is already in the bundle.
void showKeyReferenceDialog(
  BuildContext context, {
  required AppSettings settings,
  required bool canCustomize,
}) {
  unawaited(
    reference.showKeyReferenceDialog(
      context,
      settings: settings,
      canCustomize: canCustomize,
    ),
  );
}

/// Nothing to prefetch off the web.
Future<void> prefetchKeyReferenceDialog() async {}
