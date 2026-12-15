import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';

part 'app_colors.dart';
part 'app_component_themes.dart';
part 'app_control_themes.dart';
part 'app_data_text.dart';
part 'app_semantic_colors.dart';
part 'app_typography.dart';

/// Brand palette and the "Clear Sky" (晴空) theme.
///
/// The color roles live in [AppColors], the type scale in `app_typography.dart`
/// and the component styling in the `app_*_themes.dart` parts, so each file
/// stays inside the 300-line ceiling of the strict quality gates.
abstract final class AppTheme {
  static ColorScheme get lightScheme => const ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.lightPrimary,
    onPrimary: AppColors.lightOnPrimary,
    primaryContainer: AppColors.lightPrimaryContainer,
    onPrimaryContainer: AppColors.lightOnPrimaryContainer,
    inversePrimary: AppColors.lightInversePrimary,
    secondary: AppColors.lightSecondary,
    onSecondary: AppColors.lightOnSecondary,
    secondaryContainer: AppColors.lightSecondaryContainer,
    onSecondaryContainer: AppColors.lightOnSecondaryContainer,
    tertiary: AppColors.lightTertiary,
    onTertiary: AppColors.lightOnTertiary,
    tertiaryContainer: AppColors.lightTertiaryContainer,
    onTertiaryContainer: AppColors.lightOnTertiaryContainer,
    error: AppColors.lightError,
    onError: AppColors.lightOnError,
    errorContainer: AppColors.lightErrorContainer,
    onErrorContainer: AppColors.lightOnErrorContainer,
    surface: AppColors.lightSurface,
    onSurface: AppColors.lightOnSurface,
    onSurfaceVariant: AppColors.lightOnSurfaceVariant,
    surfaceContainerLowest: AppColors.lightSurfaceContainerLowest,
    surfaceContainerLow: AppColors.lightSurfaceContainerLow,
    surfaceContainer: AppColors.lightSurfaceContainer,
    surfaceContainerHigh: AppColors.lightSurfaceContainerHigh,
    surfaceContainerHighest: AppColors.lightSurfaceContainerHighest,
    inverseSurface: AppColors.lightInverseSurface,
    onInverseSurface: AppColors.lightOnInverseSurface,
    outline: AppColors.lightOutline,
    outlineVariant: AppColors.lightOutlineVariant,
    shadow: AppColors.lightShadow,
    scrim: AppColors.lightScrim,
    surfaceTint: AppColors.lightPrimary,
  );

  static ColorScheme get darkScheme => const ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.darkPrimary,
    onPrimary: AppColors.darkOnPrimary,
    primaryContainer: AppColors.darkPrimaryContainer,
    onPrimaryContainer: AppColors.darkOnPrimaryContainer,
    inversePrimary: AppColors.darkInversePrimary,
    secondary: AppColors.darkSecondary,
    onSecondary: AppColors.darkOnSecondary,
    secondaryContainer: AppColors.darkSecondaryContainer,
    onSecondaryContainer: AppColors.darkOnSecondaryContainer,
    tertiary: AppColors.darkTertiary,
    onTertiary: AppColors.darkOnTertiary,
    tertiaryContainer: AppColors.darkTertiaryContainer,
    onTertiaryContainer: AppColors.darkOnTertiaryContainer,
    error: AppColors.darkError,
    onError: AppColors.darkOnError,
    errorContainer: AppColors.darkErrorContainer,
    onErrorContainer: AppColors.darkOnErrorContainer,
    surface: AppColors.darkSurface,
    onSurface: AppColors.darkOnSurface,
    onSurfaceVariant: AppColors.darkOnSurfaceVariant,
    surfaceContainerLowest: AppColors.darkSurfaceContainerLowest,
    surfaceContainerLow: AppColors.darkSurfaceContainerLow,
    surfaceContainer: AppColors.darkSurfaceContainer,
    surfaceContainerHigh: AppColors.darkSurfaceContainerHigh,
    surfaceContainerHighest: AppColors.darkSurfaceContainerHighest,
    inverseSurface: AppColors.darkInverseSurface,
    onInverseSurface: AppColors.darkOnInverseSurface,
    outline: AppColors.darkOutline,
    outlineVariant: AppColors.darkOutlineVariant,
    shadow: AppColors.darkShadow,
    scrim: AppColors.darkScrim,
    surfaceTint: AppColors.darkPrimary,
  );

  static ThemeData get light => _build(
    lightScheme,
    const AppSemanticColors(
      success: AppColors.lightSuccess,
      onSuccess: AppColors.lightOnSuccess,
      successContainer: AppColors.lightSuccessContainer,
      onSuccessContainer: AppColors.lightOnSuccessContainer,
    ),
  );

  static ThemeData get dark => _build(
    darkScheme,
    const AppSemanticColors(
      success: AppColors.darkSuccess,
      onSuccess: AppColors.darkOnSuccess,
      successContainer: AppColors.darkSuccessContainer,
      onSuccessContainer: AppColors.darkOnSuccessContainer,
    ),
  );

  static ThemeData _build(ColorScheme scheme, AppSemanticColors semantic) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      fontFamily: qsoFontFamily,
    );
    final textTheme = _appTextTheme(base, scheme);

    var theme = _surfaceThemes(base, scheme, textTheme);
    theme = _overlayThemes(theme, scheme, textTheme);
    theme = _inputThemes(theme, scheme, textTheme);
    theme = _dropdownThemes(theme, scheme, textTheme);
    theme = _buttonThemes(theme, scheme, textTheme);
    theme = _selectionThemes(theme, scheme, textTheme);
    theme = _switchThemes(theme, scheme);
    return theme.copyWith(
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      extensions: [semantic],
    );
  }
}
