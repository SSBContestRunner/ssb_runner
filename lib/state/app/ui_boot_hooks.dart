import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/settings/app_settings.dart';

/// The two hooks that need `lib/ui/`: font loading and the deferred settings /
/// keyboard-reference prefetch.
@immutable
class UiBootHooks {
  const new({required this.loadFonts, this.prefetchDeferredUi});

  final Future<void> Function(Locale locale) loadFonts;

  /// Loads the deferred settings and keyboard-reference parts during idle
  /// time.
  final Future<void> Function(AppSettings? settings)? prefetchDeferredUi;
}
