import 'package:flutter/material.dart';

abstract final class PrintPalGradients {
  static const oceanHeader = LinearGradient(
    stops: [0, 0.54, 1],
    colors: [Color(0xFF112B42), Color(0xFF11546A), Color(0xFF00665D)],
  );

  static const primaryAction = LinearGradient(
    colors: [Color(0xFF005D55), Color(0xFF096A60)],
  );
}

ThemeData printPalTheme() {
  const canvas = Color(0xFFF4F7F9);
  const deepTeal = Color(0xFF00645B);
  const ink = Color(0xFF182A34);
  const mist = Color(0xFFDCEFEB);
  final colors = ColorScheme.fromSeed(seedColor: deepTeal).copyWith(
    primary: deepTeal,
    onPrimary: Colors.white,
    primaryContainer: mist,
    onPrimaryContainer: const Color(0xFF084B43),
    secondary: const Color(0xFF345E77),
    secondaryContainer: const Color(0xFFDDEBF4),
    onSecondaryContainer: const Color(0xFF254760),
    tertiary: const Color(0xFF715000),
    tertiaryContainer: const Color(0xFFFFEFC9),
    onTertiaryContainer: const Color(0xFF634400),
    error: const Color(0xFFA02B40),
    onError: Colors.white,
    errorContainer: const Color(0xFFFBE9ED),
    onErrorContainer: const Color(0xFF811C34),
    surface: Colors.white,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: const Color(0xFFEEF3F6),
    surfaceContainer: const Color(0xFFE8EFF3),
    surfaceContainerHigh: const Color(0xFFDFE9EF),
    surfaceContainerHighest: const Color(0xFFD7E3E9),
    onSurface: ink,
    onSurfaceVariant: const Color(0xFF506570),
    outline: const Color(0xFF70858F),
    outlineVariant: const Color(0xFFD6E1E7),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: 'DM Sans',
    scaffoldBackgroundColor: canvas,
    visualDensity: VisualDensity.standard,
  );
  final text = base.textTheme;
  final typography = text.copyWith(
    headlineLarge: text.headlineLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -1,
      height: 1.15,
    ),
    headlineMedium: text.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.8,
      height: 1.2,
    ),
    headlineSmall: text.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.55,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
    titleLarge: text.titleLarge?.copyWith(
      fontSize: 20,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.35,
      height: 1.25,
    ),
    titleMedium: text.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
      height: 1.3,
    ),
    titleSmall: text.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    bodyLarge: text.bodyLarge?.copyWith(letterSpacing: 0, height: 1.45),
    bodyMedium: text.bodyMedium?.copyWith(letterSpacing: 0, height: 1.42),
    bodySmall: text.bodySmall?.copyWith(
      fontSize: 13,
      letterSpacing: 0,
      height: 1.4,
    ),
    labelLarge: text.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    labelMedium: text.labelMedium?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
  );

  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );
  final fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: colors.outline),
  );
  final selectedLabel = typography.labelMedium?.copyWith(color: colors.primary);
  final restingLabel = typography.labelMedium?.copyWith(
    color: colors.onSurfaceVariant,
  );

  return base.copyWith(
    textTheme: typography,
    appBarTheme: AppBarThemeData(
      backgroundColor: canvas,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      toolbarHeight: 64,
      titleTextStyle: typography.titleLarge?.copyWith(color: ink),
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      errorMaxLines: 3,
      fillColor: colors.surface,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: buttonShape,
        textStyle: typography.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: buttonShape,
        textStyle: typography.labelLarge,
        side: BorderSide(color: colors.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: buttonShape,
        textStyle: typography.labelLarge,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.primaryContainer,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? selectedLabel
            : restingLabel,
      ),
      elevation: 0,
      height: 68,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.primaryContainer,
      selectedLabelTextStyle: selectedLabel,
      unselectedLabelTextStyle: restingLabel,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surface,
      selectedColor: colors.primaryContainer,
      side: BorderSide(color: colors.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      labelStyle: typography.labelMedium,
      padding: const EdgeInsets.all(8),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titleTextStyle: typography.headlineSmall?.copyWith(color: ink),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
