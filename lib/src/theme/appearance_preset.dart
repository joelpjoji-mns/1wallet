import 'package:flutter/foundation.dart';

import '../data/ledger_models.dart';

/// The three glass looks offered instead of individual optics sliders.
///
/// The synced glass fields in [LedgerPreferences] stay the stored source of
/// truth so older app versions keep reading them: picking a preset writes
/// every field ([applyTo]) and loading maps whatever is stored to the
/// [nearest] preset.
enum AppearancePreset {
  subtle,
  balanced,
  vivid;

  String get label => switch (this) {
    AppearancePreset.subtle => 'Subtle',
    AppearancePreset.balanced => 'Balanced',
    AppearancePreset.vivid => 'Vivid',
  };

  String get description => switch (this) {
    AppearancePreset.subtle => 'Soft frosted glass, flatter cards',
    AppearancePreset.balanced => 'The default liquid glass look',
    AppearancePreset.vivid => 'Clearer glass, brighter edges, deeper cards',
  };

  /// Glass optics this preset gives [target].
  GlassComponentOptics optics(GlassComponentTarget target) {
    if (this == AppearancePreset.balanced) {
      return GlassComponentOptics.defaultFor(target);
    }
    final subtle = this == AppearancePreset.subtle;
    return GlassComponentOptics(
      finish: AppGlassFinish.regular,
      blur: subtle ? 10.0 : 18.0,
      // Menus keep a dense tint so their text stays legible over content.
      backgroundOpacity: switch (target) {
        GlassComponentTarget.dropdownMenu => subtle ? 0.80 : 0.70,
        _ => subtle ? 0.24 : 0.10,
      },
      refractionLevel: subtle ? 0.5 : 1.6,
      specularOpacity: switch (target) {
        GlassComponentTarget.fab => subtle ? 0.35 : 0.80,
        _ => subtle ? 0.25 : 0.70,
      },
    );
  }

  GlassIntensity get _intensity => switch (this) {
    AppearancePreset.subtle => GlassIntensity.light,
    AppearancePreset.balanced => GlassIntensity.medium,
    AppearancePreset.vivid => GlassIntensity.heavy,
  };

  double get specularSaturation => switch (this) {
    AppearancePreset.subtle => 1.2,
    AppearancePreset.balanced || AppearancePreset.vivid => 2.0,
  };

  double get interactionStrength => switch (this) {
    AppearancePreset.subtle => 0.20,
    AppearancePreset.balanced => 0.35,
    AppearancePreset.vivid => 0.50,
  };

  double get surfaceContrast => switch (this) {
    AppearancePreset.subtle => 0.6,
    AppearancePreset.balanced => 1.0,
    AppearancePreset.vivid => 1.4,
  };

  double get outlineThickness => switch (this) {
    AppearancePreset.subtle || AppearancePreset.balanced => 0.4,
    AppearancePreset.vivid => 0.8,
  };

  double get outlineOpacity => switch (this) {
    AppearancePreset.subtle => 0.08,
    AppearancePreset.balanced => 0.15,
    AppearancePreset.vivid => 0.25,
  };

  double get islandOutlineThickness =>
      this == AppearancePreset.vivid ? 0.6 : 0.0;
  double get islandOutlineOpacity =>
      this == AppearancePreset.vivid ? 0.30 : 0.0;
  double get fabOutlineThickness => this == AppearancePreset.vivid ? 0.6 : 0.0;
  double get fabOutlineOpacity => this == AppearancePreset.vivid ? 0.35 : 0.0;

  /// [prefs] with every synced glass field set to this preset.
  LedgerPreferences applyTo(LedgerPreferences prefs) {
    final general = optics(GlassComponentTarget.general);
    return prefs.copyWith(
      glassFinish: general.finish,
      glassIntensity: _intensity,
      glassBlurLevel: general.blur,
      glassBackgroundOpacity: general.backgroundOpacity,
      glassRefractionLevel: general.refractionLevel,
      glassSpecularOpacity: general.specularOpacity,
      glassSpecularSaturation: specularSaturation,
      glassProgressiveBlurStrength: 0.0,
      glassInteractionStrength: interactionStrength,
      glassComponentOptics: {
        for (final target in GlassComponentTarget.values)
          target.name: optics(target),
      },
    );
  }

  /// The preset closest to the stored optics of every surface, so values
  /// saved by the old per-surface sliders still land on one of the looks.
  /// Ties go to [balanced].
  static AppearancePreset nearest(LedgerPreferences prefs) {
    var best = AppearancePreset.balanced;
    var bestDistance = best._distanceTo(prefs);
    for (final preset in AppearancePreset.values) {
      final distance = preset._distanceTo(prefs);
      if (distance < bestDistance - 1e-9) {
        best = preset;
        bestDistance = distance;
      }
    }
    return best;
  }

  double _distanceTo(LedgerPreferences prefs) {
    double gap(double a, double b, GlassOpticRange range) {
      final scaled = (a - b) / range.max;
      return scaled * scaled;
    }

    var sum = 0.0;
    for (final target in GlassComponentTarget.values) {
      final stored = prefs.opticsFor(target).clamped();
      final wanted = optics(target);
      sum +=
          gap(stored.blur, wanted.blur, GlassOpticRanges.blur) +
          gap(
            stored.backgroundOpacity,
            wanted.backgroundOpacity,
            GlassOpticRanges.backgroundOpacity,
          ) +
          gap(
            stored.refractionLevel,
            wanted.refractionLevel,
            GlassOpticRanges.refractionLevel,
          ) +
          gap(
            stored.specularOpacity,
            wanted.specularOpacity,
            GlassOpticRanges.specularOpacity,
          );
    }
    return sum;
  }
}

/// What the app renders: a [preset], or a calm, nearly opaque glass with no
/// refraction, rim or stretch when [reduceEffects] is on.
@immutable
class AppearanceLook {
  const AppearanceLook(this.preset, {this.reduceEffects = false});

  final AppearancePreset preset;
  final bool reduceEffects;

  static const _reducedBlur = 6.0;
  static final _reducedFill = GlassOpticRanges.backgroundOpacity.max;

  GlassComponentOptics optics(GlassComponentTarget target) {
    if (!reduceEffects) return preset.optics(target);
    return GlassComponentOptics(
      finish: AppGlassFinish.regular,
      blur: _reducedBlur,
      backgroundOpacity: _reducedFill,
      refractionLevel: 0.0,
      specularOpacity: 0.0,
    );
  }

  GlassComponentOptics get _general => optics(GlassComponentTarget.general);

  /// Inputs for the app-wide liquid glass theme.
  double get glassBlur => _general.blur;
  double get glassFill => _general.backgroundOpacity;
  double get glassRefraction => _general.refractionLevel;
  double get glassSpecular => _general.specularOpacity;
  double get glassSaturation => reduceEffects ? 1.0 : preset.specularSaturation;
  double get glassInteraction =>
      reduceEffects ? 0.0 : preset.interactionStrength;

  @override
  bool operator ==(Object other) =>
      other is AppearanceLook &&
      other.preset == preset &&
      other.reduceEffects == reduceEffects;

  @override
  int get hashCode => Object.hash(preset, reduceEffects);
}
