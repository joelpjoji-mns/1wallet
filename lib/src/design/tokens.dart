import 'package:flutter/material.dart';

abstract final class AppSpacing {
  /// Hairline gap, e.g. between a stacked title and its subtitle.
  static const double xxxs = 2;
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

abstract final class AppRadii {
  /// Micro elements: bars, progress tracks, swatches, tiny status tags.
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 14;
  static const double lg = 22;
  static const double xl = 28;
  static const double pill = 999;
}

/// Font families that are not part of the Material type scale.
abstract final class AppFonts {
  /// Machine-readable text: version strings, raw SMS/notification bodies,
  /// diagnostics and logs.
  static const String mono = 'monospace';
}

abstract final class AppSizes {
  static const double islandActionSize = 64;
  static const double bottomBarContentHeight = 80;
  // GlassTabBar includes internal top/bottom padding around its
  // configured bar height, so this is its measured outer extent.
  static const double bottomBar = bottomBarContentHeight + 4;
  static const double bottomBarGap =
      AppSpacing.xs; // was AppSpacing.sm (12 -> 6)
  static const double bottomBarOuterVerticalPadding = 0;
  static const double bottomBarClearance =
      bottomBar + bottomBarOuterVerticalPadding * 2 + bottomBarGap;
  static const double rowLarge = 76;
  static const double islandMaxWidth = 430;

  /// Full-width primary call-to-action height (onboarding/setup/form submit).
  static const double ctaHeight = 56;
}

abstract final class AppColors {
  static const Color primary = Color(0xFFFA233B); // Apple Music Red
  static const Color secondary = Color(0xFF8B929E); // Neutral cool grey
  static const Color tertiary = Color(0xFFFA233B); // Red

  static const Color positiveLight = Color(0xFF137A3A);
  static const Color positiveDark = Color(0xFF8ED99F);
  static const Color dangerLight = Color(0xFFBA1A1A);
  static const Color dangerDark = Color(0xFFFFB4AB);
  static const Color warning = Color(0xFF946200);
  static const Color lightBackground = Color(0xFFF8FAFC);
  static const Color darkBackground = Color(0xFF101318);
  static const Color clearGlassWhite = Color(0x06FFFFFF);
  static const Color amoledBackground = Color(0xFF000000);

  /// AMOLED surface-container ramp (low → highest) at full surface contrast.
  /// AppTheme lerps from [amoledBackground] towards these.
  static const Color amoledSurfaceLow = Color(0xFF1E2026);
  static const Color amoledSurface = Color(0xFF262832);
  static const Color amoledSurfaceHigh = Color(0xFF30333E);
  static const Color amoledSurfaceHighest = Color(0xFF3C3F4D);

  /// AMOLED glass tint at full surface contrast (root GlassTheme).
  static const Color amoledGlassTint = Color(0xFF383A44);

  /// Light surface-container ramp at full surface contrast; AppTheme lerps
  /// from white towards these.
  static const Color lightSurfaceLow = Color(0xFFE8EDF3);
  static const Color lightSurface = Color(0xFFD1D9E4);
  static const Color lightSurfaceHigh = Color(0xFF9EB0C6);
  static const Color lightSurfaceHighest = Color(0xFF94A3B8);

  /// Light-theme text and outline roles.
  static const Color lightOnSurface = Color(0xFF0F172A);
  static const Color lightOnSurfaceVariant = Color(0xFF475569);
  static const Color lightOutline = Color(0xFF94A3B8);
  static const Color lightOutlineVariant = Color(0xFFE2E8F0);

  /// Input hint text.
  static const Color hintDark = Color(0xFF94A3B8);
  static const Color hintLight = Color(0xFF64748B);
  static const Color launchBackground = Color(0xFF0F1820);
  static const Color launchBackgroundDeep = Color(0xFF0B1218);
  static const Color launchPrimary = Color(0xFFA9C7FF);
  static const Color launchTertiary = Color(0xFF9BDDB5);
  static const Color launchGold = Color(0xFFDFC894);
  static const Color launchText = Color(0xFFF4F7FB);
  static const Color launchMutedText = Color(0xFFC8D3DF);

  /// Colour stored for accounts created during onboarding (persisted data;
  /// equals Material's blueAccent and must not change).
  static const Color defaultAccountColor = Color(0xFF448AFF);

  static const List<Color> accountPalette = [
    // Original colors
    Color(0xFF315DA8),
    Color(0xFF2F6B4F),
    Color(0xFF6B5F47),
    Color(0xFF7C4DFF),
    Color(0xFF006A6A),
    Color(0xFFA84731),
    Color(0xFF7256A8),
    Color(0xFF3D6A25),

    // Additional Material-like curated colors
    Color(0xFFD32F2F), // Red
    Color(0xFFC2185B), // Pink
    Color(0xFF7B1FA2), // Purple
    Color(0xFF512DA8), // Deep Purple
    Color(0xFF303F9F), // Indigo
    Color(0xFF1976D2), // Blue
    Color(0xFF0288D1), // Light Blue
    Color(0xFF0097A7), // Cyan
    Color(0xFF00796B), // Teal
    Color(0xFF388E3C), // Green
    Color(0xFF689F38), // Light Green
    Color(0xFFAFB42B), // Lime
    Color(0xFFFBC02D), // Yellow
    Color(0xFFFFA000), // Amber
    Color(0xFFF57C00), // Orange
    Color(0xFFE64A19), // Deep Orange
    Color(0xFF5D4037), // Brown
    Color(0xFF616161), // Grey
    Color(0xFF455A64), // Blue Grey
    // More vibrant modern tones
    Color(0xFFE040FB), // Vibrant Purple
    Color(0xFF536DFE), // Vibrant Blue
    Color(0xFF18FFFF), // Vibrant Cyan
    Color(0xFF00E676), // Vibrant Green
    Color(0xFFFFEA00), // Vibrant Yellow
    Color(0xFFFF3D00), // Vibrant Red
  ];
}

extension ColorAlpha on Color {
  Color withAlphaFactor(double opacity) =>
      withAlpha((opacity.clamp(0, 1) * 255).round());
}

/// Contrast helpers that keep palette glyphs legible (WCAG ≥ 3:1).
abstract final class AppContrast {
  static const double minGlyphRatio = 3.0;

  static double ratio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// White or black, whichever reads better on a solid [fill].
  static Color onSolid(Color fill) =>
      ratio(fill, Colors.white) >= ratio(fill, Colors.black)
      ? Colors.white
      : Colors.black;

  /// The tinted badge background: [hue] at [tintAlpha] over [backdrop].
  static Color tint(Color hue, Color backdrop, double tintAlpha) =>
      Color.alphaBlend(hue.withAlphaFactor(tintAlpha), backdrop);

  /// [hue] shifted in lightness (same hue) until it reaches
  /// [minGlyphRatio] against [background].
  static Color glyphOn(Color hue, Color background) {
    final opaque = hue.withAlpha(255);
    if (ratio(opaque, background) >= minGlyphRatio) return opaque;
    final lighten =
        ratio(Colors.white, background) >= ratio(Colors.black, background);
    final hsl = HSLColor.fromColor(opaque);
    for (var step = 1; step <= 50; step++) {
      final lightness = (hsl.lightness + (lighten ? 0.02 : -0.02) * step).clamp(
        0.0,
        1.0,
      );
      final candidate = hsl.withLightness(lightness).toColor();
      if (ratio(candidate, background) >= minGlyphRatio) return candidate;
    }
    return lighten ? Colors.white : Colors.black;
  }
}

/// Semantic money/status colours that Material's [ColorScheme] has no role
/// for. Danger/negative uses `scheme.error`.
extension AppSemanticColors on ColorScheme {
  /// Income, gains, success and "installed/healthy" states.
  Color get positive => brightness == Brightness.dark
      ? AppColors.positiveDark
      : AppColors.positiveLight;

  /// Attention / pending / partially-granted states. Mirrors the app's
  /// long-standing `MetricTone.warning` mapping.
  Color get warning => secondary;
}

/// Selectable accent seeds shown in Theme → Accent & colors.
class ThemeAccentOption {
  const ThemeAccentOption({required this.name, required this.color});

  final String name;
  final Color color;
}

abstract final class AppThemeAccents {
  static const crimson = Color(0xFFFA233B); // Apple Music Red (Default)
  static const sapphire = Color(0xFF007AFF); // iOS Blue
  static const violet = Color(0xFF7C3AED); // Electric Violet
  static const emerald = Color(0xFF10B981); // Emerald Green
  static const orange = Color(0xFFFF6B00); // Sunset Orange
  static const rose = Color(0xFFF43F5E); // Rose Pink
  static const cyan = Color(0xFF06B6D4); // Ocean Cyan
  static const indigo = Color(0xFF4F46E5); // Royal Indigo
  static const amber = Color(0xFFF59E0B); // Amber Gold
  static const magenta = Color(0xFFEC4899); // Bubblegum Magenta
  static const slate = Color(0xFF64748B); // Nordic Slate

  static const List<ThemeAccentOption> options = [
    ThemeAccentOption(name: 'Crimson', color: crimson),
    ThemeAccentOption(name: 'Sapphire', color: sapphire),
    ThemeAccentOption(name: 'Violet', color: violet),
    ThemeAccentOption(name: 'Emerald', color: emerald),
    ThemeAccentOption(name: 'Orange', color: orange),
    ThemeAccentOption(name: 'Rose', color: rose),
    ThemeAccentOption(name: 'Cyan', color: cyan),
    ThemeAccentOption(name: 'Indigo', color: indigo),
    ThemeAccentOption(name: 'Amber', color: amber),
    ThemeAccentOption(name: 'Magenta', color: magenta),
    ThemeAccentOption(name: 'Slate', color: slate),
  ];
}
