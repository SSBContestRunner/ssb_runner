part of 'app_theme.dart';

TextTheme _appTextTheme(ThemeData base, ColorScheme scheme) {
  final textTheme = base.textTheme
      .apply(
        fontFamily: qsoFontFamily,
        fontFamilyFallback: appFontFallback,
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      )
      .copyWith(
        titleLarge: _titleLarge(base.textTheme, scheme),
        titleMedium: _titleMedium(base.textTheme, scheme),
        titleSmall: _titleSmall(base.textTheme, scheme),
        bodyMedium: _bodyMedium(base.textTheme, scheme),
        bodySmall: _bodySmall(base.textTheme, scheme),
        labelLarge: _labelLarge(base.textTheme),
        labelMedium: _labelMedium(base.textTheme, scheme),
        labelSmall: _labelSmall(base.textTheme, scheme),
      );
  return textTheme;
}

TextStyle? _titleLarge(TextTheme base, ColorScheme scheme) =>
    base.titleLarge?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 20,
      height: 26 / 20,
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );

TextStyle? _titleMedium(TextTheme base, ColorScheme scheme) =>
    base.titleMedium?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 15,
      height: 20 / 15,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
      color: scheme.onSurface,
    );

TextStyle? _titleSmall(TextTheme base, ColorScheme scheme) =>
    base.titleSmall?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 14,
      height: 20 / 14,
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );

TextStyle? _bodyMedium(TextTheme base, ColorScheme scheme) =>
    base.bodyMedium?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 14,
      height: 20 / 14,
      color: scheme.onSurface,
    );

TextStyle? _bodySmall(TextTheme base, ColorScheme scheme) =>
    base.bodySmall?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 12,
      height: 17 / 12,
      letterSpacing: 0.2,
      color: scheme.onSurfaceVariant,
    );

TextStyle? _labelLarge(TextTheme base) => base.labelLarge?.copyWith(
  fontFamily: qsoFontFamily,
  fontFamilyFallback: appFontFallback,
  fontSize: 13,
  height: 18 / 13,
  fontWeight: FontWeight.w500,
  letterSpacing: 0.1,
);

TextStyle? _labelMedium(TextTheme base, ColorScheme scheme) =>
    base.labelMedium?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 13,
      height: 18 / 13,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.2,
      color: scheme.onSurfaceVariant,
    );

TextStyle? _labelSmall(TextTheme base, ColorScheme scheme) =>
    base.labelSmall?.copyWith(
      fontFamily: qsoFontFamily,
      fontFamilyFallback: appFontFallback,
      fontSize: 12,
      height: 17 / 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.5,
      color: scheme.onSurfaceVariant,
    );
