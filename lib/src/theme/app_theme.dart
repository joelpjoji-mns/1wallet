import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../design/tokens.dart';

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

abstract final class AppTheme {
  /// Accent-tinted glass pill shared by every secondary button, matching
  /// [AppActionButton] (e.g. the "Manage" action on the accounts widget).
  static ButtonStyle accentGlassButtonStyle({
    required Color accent,
    required Brightness brightness,
    required Color disabledColor,
    TextStyle? textStyle,
    bool prominent = false,
  }) {
    final dark = brightness == Brightness.dark;
    // Primary actions use a stronger tint of the same glass so they still lead.
    final tint = accent.withValues(
      alpha: prominent ? (dark ? 0.30 : 0.20) : (dark ? 0.16 : 0.10),
    );
    final edge = accent.withValues(
      alpha: prominent ? (dark ? 0.55 : 0.45) : (dark ? 0.25 : 0.20),
    );
    return ButtonStyle(
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.disabled) ? disabledColor : accent,
      ),
      iconColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.disabled) ? disabledColor : accent,
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? tint.withValues(alpha: tint.a * 0.38)
            : tint,
      ),
      overlayColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.pressed)
            ? accent.withValues(alpha: 0.14)
            : states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)
            ? accent.withValues(alpha: 0.08)
            : null,
      ),
      side: WidgetStateProperty.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.disabled)
              ? edge.withValues(alpha: edge.a * 0.38)
              : edge,
          width: 0.5,
        ),
      ),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      textStyle: textStyle == null
          ? null
          : WidgetStatePropertyAll(
              textStyle.copyWith(fontWeight: FontWeight.w700),
            ),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
    );
  }

  static Color adjustColorIntensity(
    Color color,
    double intensity, {
    Brightness brightness = Brightness.light,
  }) {
    if (intensity == 1.0) return color;
    final hsl = HSLColor.fromColor(color);

    if (intensity > 1.0) {
      // Boost saturation beyond the base value
      final boost = ((intensity - 1.0) * 0.5).clamp(0.0, 0.5);
      return hsl
          .withSaturation((hsl.saturation + boost).clamp(0.0, 1.0))
          .toColor();
    }

    // intensity < 1.0: desaturate AND lerp lightness toward the neutral extreme
    // so that at intensity=0 the color is essentially pure black (dark) or
    // pure white (light), matching the user's "transparent / no-color" intent.
    final t = intensity.clamp(0.0, 1.0);
    final newSaturation = (hsl.saturation * t).clamp(0.0, 1.0);
    // Target lightness: near-black for dark themes, near-white for light themes
    final targetLightness = brightness == Brightness.dark ? 0.12 : 0.92;
    final newLightness = lerpDouble(
      targetLightness,
      hsl.lightness,
      t,
    )!.clamp(0.0, 1.0);
    return hsl
        .withSaturation(newSaturation)
        .withLightness(newLightness)
        .toColor();
  }

  static ThemeData light({
    ColorScheme? systemColorScheme,
    Color? customAccentColor,
    double colorIntensity = 1.0,
    bool useSystemColor = true,
    double surfaceContrast = 1.0,
    double outlineThickness = 0.4,
    double outlineOpacity = 0.15,
    double islandOutlineThickness = 0.0,
    double islandOutlineOpacity = 0.0,
    double fabOutlineThickness = 0.0,
    double fabOutlineOpacity = 0.0,
  }) => _theme(
    Brightness.light,
    systemColorScheme: systemColorScheme,
    customAccentColor: customAccentColor,
    colorIntensity: colorIntensity,
    useSystemColor: useSystemColor,
    surfaceContrast: surfaceContrast,
    outlineThickness: outlineThickness,
    outlineOpacity: outlineOpacity,
    islandOutlineThickness: islandOutlineThickness,
    islandOutlineOpacity: islandOutlineOpacity,
    fabOutlineThickness: fabOutlineThickness,
    fabOutlineOpacity: fabOutlineOpacity,
  );

  static ThemeData amoled({
    ColorScheme? systemColorScheme,
    Color? customAccentColor,
    double colorIntensity = 1.0,
    bool useSystemColor = true,
    double surfaceContrast = 1.0,
    double outlineThickness = 0.4,
    double outlineOpacity = 0.15,
    double islandOutlineThickness = 0.0,
    double islandOutlineOpacity = 0.0,
    double fabOutlineThickness = 0.0,
    double fabOutlineOpacity = 0.0,
  }) => _theme(
    Brightness.dark,
    amoled: true,
    systemColorScheme: systemColorScheme,
    customAccentColor: customAccentColor,
    colorIntensity: colorIntensity,
    useSystemColor: useSystemColor,
    surfaceContrast: surfaceContrast,
    outlineThickness: outlineThickness,
    outlineOpacity: outlineOpacity,
    islandOutlineThickness: islandOutlineThickness,
    islandOutlineOpacity: islandOutlineOpacity,
    fabOutlineThickness: fabOutlineThickness,
    fabOutlineOpacity: fabOutlineOpacity,
  );

  static ThemeData _theme(
    Brightness brightness, {
    bool amoled = false,
    ColorScheme? systemColorScheme,
    Color? customAccentColor,
    double colorIntensity = 1.0,
    bool useSystemColor = true,
    double surfaceContrast = 1.0,
    double outlineThickness = 0.4,
    double outlineOpacity = 0.15,
    double islandOutlineThickness = 0.0,
    double islandOutlineOpacity = 0.0,
    double fabOutlineThickness = 0.0,
    double fabOutlineOpacity = 0.0,
  }) {
    final dark = brightness == Brightness.dark;

    final effectiveSeedColor = adjustColorIntensity(
      customAccentColor ?? AppColors.primary,
      colorIntensity,
      brightness: brightness,
    );

    ColorScheme baseScheme;
    if (useSystemColor &&
        systemColorScheme != null &&
        systemColorScheme.brightness == brightness) {
      if (colorIntensity == 1.0) {
        baseScheme = systemColorScheme;
      } else {
        baseScheme = systemColorScheme.copyWith(
          primary: adjustColorIntensity(
            systemColorScheme.primary,
            colorIntensity,
            brightness: brightness,
          ),
          secondary: adjustColorIntensity(
            systemColorScheme.secondary,
            colorIntensity,
            brightness: brightness,
          ),
          tertiary: adjustColorIntensity(
            systemColorScheme.tertiary,
            colorIntensity,
            brightness: brightness,
          ),
          primaryContainer: adjustColorIntensity(
            systemColorScheme.primaryContainer,
            colorIntensity,
            brightness: brightness,
          ),
          secondaryContainer: adjustColorIntensity(
            systemColorScheme.secondaryContainer,
            colorIntensity,
            brightness: brightness,
          ),
          tertiaryContainer: adjustColorIntensity(
            systemColorScheme.tertiaryContainer,
            colorIntensity,
            brightness: brightness,
          ),
        );
      }
    } else {
      baseScheme = ColorScheme.fromSeed(
        seedColor: effectiveSeedColor,
        brightness: brightness,
      );
      if (colorIntensity != 1.0) {
        baseScheme = baseScheme.copyWith(
          primary: adjustColorIntensity(
            baseScheme.primary,
            colorIntensity,
            brightness: brightness,
          ),
          secondary: adjustColorIntensity(
            baseScheme.secondary,
            colorIntensity,
            brightness: brightness,
          ),
          tertiary: adjustColorIntensity(
            baseScheme.tertiary,
            colorIntensity,
            brightness: brightness,
          ),
          primaryContainer: adjustColorIntensity(
            baseScheme.primaryContainer,
            colorIntensity,
            brightness: brightness,
          ),
        );
      }
    }

    final scaledContrast = surfaceContrast * 0.30;

    final effectiveSurfaceLow = amoled
        ? Color.lerp(
            AppColors.amoledBackground,
            const Color(0xFF1E2026),
            scaledContrast,
          )!
        : dark
        ? Color.lerp(
            baseScheme.surface,
            baseScheme.surfaceContainerLow,
            scaledContrast,
          )!
        : Color.lerp(
            const Color(0xFFFFFFFF),
            const Color(0xFFE8EDF3),
            scaledContrast,
          )!;
    final effectiveSurface = amoled
        ? Color.lerp(
            AppColors.amoledBackground,
            const Color(0xFF262832),
            scaledContrast,
          )!
        : dark
        ? Color.lerp(
            baseScheme.surface,
            baseScheme.surfaceContainer,
            scaledContrast,
          )!
        : Color.lerp(
            const Color(0xFFFFFFFF),
            const Color(0xFFD1D9E4),
            scaledContrast,
          )!;
    final effectiveSurfaceHigh = amoled
        ? Color.lerp(
            AppColors.amoledBackground,
            const Color(0xFF30333E),
            scaledContrast,
          )!
        : dark
        ? Color.lerp(
            baseScheme.surface,
            baseScheme.surfaceContainerHigh,
            scaledContrast,
          )!
        : Color.lerp(
            const Color(0xFFFFFFFF),
            const Color(0xFF9EB0C6),
            scaledContrast,
          )!;
    final effectiveSurfaceHighest = amoled
        ? Color.lerp(
            AppColors.amoledBackground,
            const Color(0xFF3C3F4D),
            scaledContrast,
          )!
        : dark
        ? Color.lerp(
            baseScheme.surface,
            baseScheme.surfaceContainerHighest,
            scaledContrast,
          )!
        : Color.lerp(
            const Color(0xFFFFFFFF),
            const Color(0xFF536D8D),
            scaledContrast,
          )!;

    final scheme = baseScheme.copyWith(
      primaryContainer: dark
          ? Color.lerp(effectiveSurfaceHigh, baseScheme.primaryContainer, 0.65)
          : Color.lerp(
              const Color(0xFFE2E8F0),
              baseScheme.primaryContainer,
              0.65,
            ),
      error: dark ? AppColors.dangerDark : AppColors.dangerLight,
      surface: amoled
          ? AppColors.amoledBackground
          : dark
          ? baseScheme.surface
          : const Color(0xFFFFFFFF),
      surfaceContainerLowest: amoled
          ? AppColors.amoledBackground
          : dark
          ? baseScheme.surfaceContainerLowest
          : const Color(0xFFFFFFFF),
      surfaceContainerLow: effectiveSurfaceLow,
      surfaceContainer: effectiveSurface,
      surfaceContainerHigh: effectiveSurfaceHigh,
      surfaceContainerHighest: effectiveSurfaceHighest,
      onSurface: dark ? baseScheme.onSurface : const Color(0xFF0F172A),
      onSurfaceVariant: dark
          ? baseScheme.onSurfaceVariant
          : const Color(0xFF475569),
      outline: dark ? baseScheme.outline : const Color(0xFF94A3B8),
      outlineVariant: dark
          ? baseScheme.outlineVariant
          : const Color(0xFFE2E8F0),
    );

    // `ThemeData.fontFamily` only applies to the *default* text theme; an
    // explicit `textTheme` (like this one) keeps Typography's platform font
    // (Roboto / SF) unless the family is applied here as well.
    final baseTypography = dark
        ? Typography.material2021().white
        : Typography.material2021().black;
    final textTheme = baseTypography
        .apply(
          fontFamily: 'Inter',
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
        )
        .copyWith(
          labelLarge:
              (dark
                      ? Typography.material2021().white.labelLarge
                      : Typography.material2021().black.labelLarge)
                  ?.copyWith(color: scheme.onSurface, fontFamily: 'Inter'),
          labelMedium:
              (dark
                      ? Typography.material2021().white.labelMedium
                      : Typography.material2021().black.labelMedium)
                  ?.copyWith(color: scheme.onSurface, fontFamily: 'Inter'),
          labelSmall:
              (dark
                      ? Typography.material2021().white.labelSmall
                      : Typography.material2021().black.labelSmall)
                  ?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFamily: 'Inter',
                  ),
        );

    final customBorderColor = (dark ? Colors.white : scheme.outlineVariant)
        .withValues(alpha: outlineOpacity.clamp(0.0, 1.0));
    final customBorderSide = outlineThickness > 0
        ? BorderSide(color: customBorderColor, width: outlineThickness)
        : BorderSide.none;

    final glassButtonStyle = accentGlassButtonStyle(
      accent: scheme.primary,
      brightness: brightness,
      disabledColor: scheme.onSurface.withValues(alpha: 0.38),
      textStyle: textTheme.labelLarge,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Inter',
      canvasColor: scheme.surfaceContainerHigh,
      scaffoldBackgroundColor: amoled
          ? AppColors.amoledBackground
          : dark
          ? AppColors.darkBackground
          : AppColors.lightBackground,
      visualDensity: VisualDensity.standard,
      textTheme: textTheme,
      iconTheme: IconThemeData(color: scheme.onSurface),
      filledButtonTheme: FilledButtonThemeData(
        style: accentGlassButtonStyle(
          accent: scheme.primary,
          brightness: brightness,
          disabledColor: scheme.onSurface.withValues(alpha: 0.38),
          textStyle: textTheme.labelLarge,
          prominent: true,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(style: glassButtonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(style: glassButtonStyle),
      textButtonTheme: TextButtonThemeData(style: glassButtonStyle),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: scheme.onSurface,
          disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.onPrimary;
            }
            return scheme.onSurface;
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.primary;
            }
            return scheme.surfaceContainerHigh;
          }),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: customBorderSide,
        ),
        textStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w500,
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              side: customBorderSide,
            ),
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              side: customBorderSide,
            ),
          ),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
          iconColor: WidgetStatePropertyAll(scheme.onSurface),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.primaryContainer,
        disabledColor: scheme.surfaceContainerHigh.withValues(alpha: 0.38),
        deleteIconColor: scheme.onSurfaceVariant,
        labelStyle: textTheme.labelMedium?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(
          color: scheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
        side: customBorderSide,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xxs,
        ),
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: scheme.primary,
        barBackgroundColor: Colors.transparent,
        scaffoldBackgroundColor: amoled
            ? AppColors.amoledBackground
            : dark
            ? AppColors.darkBackground
            : AppColors.lightBackground,
        textTheme: CupertinoTextThemeData(
          primaryColor: scheme.primary,
          textStyle: TextStyle(color: scheme.onSurface, fontFamily: 'Inter'),
          navActionTextStyle: TextStyle(
            color: scheme.primary,
            fontFamily: 'Inter',
          ),
        ),
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w800,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: customBorderSide,
        ),
        titleTextStyle: textTheme.headlineSmall,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: customBorderColor,
        thickness: outlineThickness > 0 ? outlineThickness : 0.5,
        space: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 1,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: customBorderSide,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        hintStyle: TextStyle(
          color: dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          fontWeight: FontWeight.w400,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: customBorderSide,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: customBorderSide,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          borderSide: BorderSide(
            color: scheme.primary,
            width: (outlineThickness * 1.5).clamp(1.0, 2.0),
          ),
        ),
      ),
      extensions: [
        AppThemeCustomization(
          surfaceContrast: surfaceContrast,
          outlineThickness: outlineThickness,
          outlineOpacity: outlineOpacity,
          islandOutlineThickness: islandOutlineThickness,
          islandOutlineOpacity: islandOutlineOpacity,
          fabOutlineThickness: fabOutlineThickness,
          fabOutlineOpacity: fabOutlineOpacity,
        ),
      ],
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: Typography.material2021().englishLike.bodyMedium!
            .merge(textTheme.bodyMedium)
            .copyWith(color: scheme.onInverseSurface),
        actionTextColor: scheme.inversePrimary,
        disabledActionTextColor: scheme.onInverseSurface.withValues(
          alpha: 0.38,
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}

@immutable
class AppThemeCustomization extends ThemeExtension<AppThemeCustomization> {
  const AppThemeCustomization({
    this.surfaceContrast = 1.0,
    this.outlineThickness = 0.4,
    this.outlineOpacity = 0.15,
    this.islandOutlineThickness = 0.0,
    this.islandOutlineOpacity = 0.0,
    this.fabOutlineThickness = 0.0,
    this.fabOutlineOpacity = 0.0,
  });

  final double surfaceContrast;
  final double outlineThickness;
  final double outlineOpacity;
  final double islandOutlineThickness;
  final double islandOutlineOpacity;
  final double fabOutlineThickness;
  final double fabOutlineOpacity;

  @override
  AppThemeCustomization copyWith({
    double? surfaceContrast,
    double? outlineThickness,
    double? outlineOpacity,
    double? islandOutlineThickness,
    double? islandOutlineOpacity,
    double? fabOutlineThickness,
    double? fabOutlineOpacity,
  }) {
    return AppThemeCustomization(
      surfaceContrast: surfaceContrast ?? this.surfaceContrast,
      outlineThickness: outlineThickness ?? this.outlineThickness,
      outlineOpacity: outlineOpacity ?? this.outlineOpacity,
      islandOutlineThickness:
          islandOutlineThickness ?? this.islandOutlineThickness,
      islandOutlineOpacity: islandOutlineOpacity ?? this.islandOutlineOpacity,
      fabOutlineThickness: fabOutlineThickness ?? this.fabOutlineThickness,
      fabOutlineOpacity: fabOutlineOpacity ?? this.fabOutlineOpacity,
    );
  }

  @override
  AppThemeCustomization lerp(
    ThemeExtension<AppThemeCustomization>? other,
    double t,
  ) {
    if (other is! AppThemeCustomization) return this;
    return AppThemeCustomization(
      surfaceContrast:
          lerpDouble(surfaceContrast, other.surfaceContrast, t) ??
          surfaceContrast,
      outlineThickness:
          lerpDouble(outlineThickness, other.outlineThickness, t) ??
          outlineThickness,
      outlineOpacity:
          lerpDouble(outlineOpacity, other.outlineOpacity, t) ?? outlineOpacity,
      islandOutlineThickness:
          lerpDouble(islandOutlineThickness, other.islandOutlineThickness, t) ??
          islandOutlineThickness,
      islandOutlineOpacity:
          lerpDouble(islandOutlineOpacity, other.islandOutlineOpacity, t) ??
          islandOutlineOpacity,
      fabOutlineThickness:
          lerpDouble(fabOutlineThickness, other.fabOutlineThickness, t) ??
          fabOutlineThickness,
      fabOutlineOpacity:
          lerpDouble(fabOutlineOpacity, other.fabOutlineOpacity, t) ??
          fabOutlineOpacity,
    );
  }
}
