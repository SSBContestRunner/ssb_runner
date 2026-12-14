import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';

/// Geometry and text styles shared by the replay and challenge header pills.
///
/// Both capsules reserve the same slot in the session header, so their width
/// math has to agree module for module.
class CapsuleMetrics {
  const new({
    required this.labelStyle,
    required this.valueStyle,
    required this.textScaler,
    required this.textDirection,
  });

  static const double padH = 9;
  static const double iconSize = 13;
  static const double iconGap = 4;
  static const double timeGap = 2;
  static const double chevronSize = 13;
  static const double chevronGap = 2;

  final TextStyle? labelStyle;
  final TextStyle? valueStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;

  /// Intrinsic width of a capsule showing [label] and the optional [value].
  double measureWidth({required String label, String? value}) {
    final labelWidth = measureText(
      label,
      labelStyle,
      textScaler,
      textDirection,
    );
    final valueWidth = value == null
        ? 0.0
        : timeGap + measureText(value, valueStyle, textScaler, textDirection);
    return padH * 2 +
        iconSize +
        iconGap +
        labelWidth +
        valueWidth +
        chevronGap +
        chevronSize;
  }
}
