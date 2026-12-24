import 'package:material_ui/material_ui.dart';
import '../platform/feel.dart';
import 'package:flutter/foundation.dart';

import 'holdfast_colors.dart';

/// Builds Holdfast's [ThemeData] for each palette.
///
/// The palettes are hand-picked rather than generated from a single seed:
/// a survival tool should feel calm and utilitarian, and each palette has a
/// job (sunlight legibility, dusk comfort, night-vision safety) that a seed
/// algorithm doesn't know about. [ColorScheme.fromSeed] still fills in the
/// dozens of secondary roles so every Material component looks consistent.
abstract final class AppTheme {
  // Day: pale greens and lake blue, with ink-dark teal for actions. High
  // contrast, because it is read in direct sunlight.
  static const _ink = Color(0xFF10262B);
  static const _lake = Color(0xFF17434F);

  // Dusk: the colours of a map by lamplight, with one warm amber accent.
  static const _deep = Color(0xFF0B1A1E);
  static const _amber = Color(0xFFFFB627);
  static const _mint = Color(0xFFA6DCC2);
  static const _paper = Color(0xFFEAF1EA);

  // Night vision: pure black and a single red hue at different intensities.
  // Blue is exactly zero and green stays tiny: those are the wavelengths
  // that undo the eye's dark adaptation.
  static const _nvRed = Color(0xFFFF2200);
  static const _nvDim = Color(0xFFB31A00);
  static const _nvFaint = Color(0xFF3A0800);

  /// Shared hazard red; overridden in night vision where everything is red.
  static const danger = Color(0xFFFF6F52);

  static ThemeData light() => _build(
    ColorScheme.fromSeed(
      seedColor: _lake,
      brightness: Brightness.light,
      primary: _lake,
      onPrimary: const Color(0xFFFBFDF8),
      primaryContainer: const Color(0xFFC5E3D3),
      onPrimaryContainer: _ink,
      secondary: const Color(0xFF2B6B4F),
      secondaryContainer: const Color(0xFFD3E6DA),
      onSecondaryContainer: _ink,
      tertiary: const Color(0xFF8A5800),
      tertiaryContainer: const Color(0xFFFFDFA3),
      onTertiaryContainer: const Color(0xFF2B1B00),
      error: const Color(0xFFB3301A),
      surface: const Color(0xFFFBFDF8),
      onSurface: _ink,
      onSurfaceVariant: const Color(0xFF40565A),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFF3F7F0),
      surfaceContainer: const Color(0xFFEDF3EB),
      surfaceContainerHigh: const Color(0xFFE4ECE2),
      surfaceContainerHighest: const Color(0xFFDAE4D8),
      outline: const Color(0xFF6B8083),
      outlineVariant: const Color(0xFFC3D0C6),
    ),
    HoldfastColors.day,
  );

  static ThemeData dark() => _build(
    ColorScheme.fromSeed(
      seedColor: _amber,
      brightness: Brightness.dark,
      primary: _amber,
      onPrimary: const Color(0xFF0D2024),
      primaryContainer: const Color(0xFF5A4210),
      onPrimaryContainer: const Color(0xFFFFE3AE),
      secondary: _mint,
      onSecondary: const Color(0xFF0D2024),
      secondaryContainer: const Color(0xFF24473F),
      onSecondaryContainer: const Color(0xFFCDEBDD),
      tertiary: _mint,
      tertiaryContainer: const Color(0xFF24473F),
      onTertiaryContainer: const Color(0xFFCDEBDD),
      error: danger,
      surface: _deep,
      onSurface: _paper,
      onSurfaceVariant: const Color(0xFFA3B8B5),
      surfaceContainerLowest: const Color(0xFF071317),
      surfaceContainerLow: const Color(0xFF0D1F24),
      surfaceContainer: const Color(0xFF0F2227),
      surfaceContainerHigh: const Color(0xFF162D32),
      surfaceContainerHighest: const Color(0xFF1F393E),
      outline: const Color(0xFF6C8683),
      outlineVariant: const Color(0xFF2B4549),
    ),
    HoldfastColors.dusk,
  );

  /// Every role maps to one of three reds so no blue or green light leaks out.
  static ThemeData nightVision() => _build(
    const ColorScheme(
      brightness: Brightness.dark,
      primary: _nvRed,
      onPrimary: Colors.black,
      primaryContainer: _nvFaint,
      onPrimaryContainer: _nvRed,
      secondary: _nvDim,
      onSecondary: Colors.black,
      secondaryContainer: _nvFaint,
      onSecondaryContainer: _nvRed,
      tertiary: _nvDim,
      onTertiary: Colors.black,
      error: _nvRed,
      onError: Colors.black,
      surface: Colors.black,
      onSurface: _nvRed,
      onSurfaceVariant: _nvDim,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: Color(0xFF0A0000),
      surfaceContainer: Color(0xFF120200),
      surfaceContainerHigh: Color(0xFF1A0300),
      surfaceContainerHighest: Color(0xFF220400),
      outline: _nvDim,
      outlineVariant: _nvFaint,
      inverseSurface: _nvRed,
      onInverseSurface: Colors.black,
      inversePrimary: _nvFaint,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
    ),
    HoldfastColors.night,
  );

  /// Body and UI text.
  static const bodyFamily = 'Barlow';

  /// Headings and figures: the condensed cut fits a time, a distance or a
  /// rank in a small space and reads like a road sign.
  static const displayFamily = 'Barlow Condensed';

  /// The type scale: Barlow throughout, with the display, headline and
  /// large-title roles in Barlow Condensed SemiBold. Sizes follow Material's
  /// scale; Barlow is a little narrower than Roboto, so body text gains a
  /// touch of letter-spacing and weight to stay easy to read outdoors.
  static TextTheme _typeScale() {
    // Geometry only (sizes, weights, spacing) with no colours: ThemeData
    // colours text from the scheme, and a coloured base would override it.
    // In night vision that would mean white text, exactly the light the
    // theme exists to keep out.
    final base = Typography.material2021().englishLike.apply(fontFamily: bodyFamily);
    TextStyle? display(TextStyle? style, {double spacing = 0}) =>
        style?.copyWith(fontFamily: displayFamily, fontWeight: FontWeight.w600, letterSpacing: spacing);
    TextStyle? body(TextStyle? style) => style?.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0.15);
    return base.copyWith(
      displayLarge: display(base.displayLarge, spacing: -0.5),
      displayMedium: display(base.displayMedium, spacing: -0.25),
      displaySmall: display(base.displaySmall),
      headlineLarge: display(base.headlineLarge)?.copyWith(fontSize: 39, height: 0.98),
      headlineMedium: display(base.headlineMedium)?.copyWith(fontSize: 31, height: 1),
      headlineSmall: display(base.headlineSmall),
      titleLarge: display(base.titleLarge, spacing: 0.2),
      titleMedium: base.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: body(base.bodyLarge),
      bodyMedium: body(base.bodyMedium),
      bodySmall: base.bodySmall?.copyWith(letterSpacing: 0.2),
      labelLarge: base.labelLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.2),
    );
  }

  static ThemeData _build(ColorScheme scheme, HoldfastColors colors) {
    final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    return ThemeData(
      colorScheme: scheme,
      extensions: [colors],
      fontFamily: bodyFamily,
      // Every button is felt as well as seen (see feel.dart).
      splashFactory: defaultTargetPlatform == TargetPlatform.android
          ? const FeltSplash(sparkle: true)
          : const FeltSplash(sparkle: false),
      // Text colour comes from the scheme explicitly, so night vision's
      // text is red by construction rather than by each widget's default.
      textTheme: _typeScale().apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface),
      scaffoldBackgroundColor: scheme.surface,
      visualDensity: VisualDensity.standard,
      // Bottom sheets and cards share one soft, rounded shape language.
      cardTheme: CardThemeData(shape: rounded, elevation: 0, color: scheme.surfaceContainer),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainer,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
        selectedColor: scheme.primaryContainer,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: rounded,
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
      ),
      // Buttons are sized for gloves and a moving car.
      filledButtonTheme: FilledButtonThemeData(style: _button()),
      outlinedButtonTheme: OutlinedButtonThemeData(style: _button()),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: rounded),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          // A consistent zoom transition everywhere, including desktop and web.
          for (final platform in TargetPlatform.values) platform: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }

  static ButtonStyle _button() => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
  );
}
