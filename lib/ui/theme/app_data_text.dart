part of 'app_theme.dart';

/// Iosevka is the primary Latin/digit face. Chinese text uses the bundled
/// per-language Noto subsets so glyphs look the same on every platform; the
/// system CJK families only cover characters outside those subsets.
const appFontFallback = <String>[
  cjkFontFamily,
  traditionalCjkFontFamily,
  japaneseCjkFontFamily,
  'PingFang SC',
  'Hiragino Sans GB',
  'Noto Sans CJK SC',
  'Noto Sans CJK JP',
  'Source Han Sans SC',
  'Microsoft YaHei',
  'WenQuanYi Micro Hei',
  'sans-serif',
];

/// The typographic knobs of [AppDataText.style] that most call sites leave at
/// their defaults, grouped so the entry point stays within four parameters.
@immutable
class AppDataTextMetrics {
  const new({
    this.fontWeight = FontWeight.w400,
    this.letterSpacing = 0.3,
    this.height,
  });

  final FontWeight fontWeight;
  final double letterSpacing;
  final double? height;
}

/// Data text (callsigns, UTC, scores, timers) uses Iosevka with tabular
/// figures so columns line up.
abstract final class AppDataText {
  static TextStyle style(
    BuildContext context, {
    double fontSize = 14,
    Color? color,
    AppDataTextMetrics metrics = const AppDataTextMetrics(),
  }) {
    return TextStyle(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: fontSize,
      fontWeight: metrics.fontWeight,
      color: color ?? Theme.of(context).colorScheme.onSurface,
      letterSpacing: metrics.letterSpacing,
      height: metrics.height,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}
