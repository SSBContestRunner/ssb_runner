import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/settings/app_settings.dart';

/// The hooks that need `lib/ui/`: font loading, font-readiness check, and the
/// deferred settings / keyboard-reference prefetch.
@immutable
class UiBootHooks {
  const new({
    required this.loadFonts,
    this.areFontsLoaded,
    this.prefetchDeferredUi,
  });

  final Future<void> Function(Locale locale) loadFonts;

  /// Whether the font subset required by a given locale is already available.
  final bool Function(Locale locale)? areFontsLoaded;

  /// Loads the deferred settings and keyboard-reference parts during idle
  /// time.
  final Future<void> Function(AppSettings? settings)? prefetchDeferredUi;
}
