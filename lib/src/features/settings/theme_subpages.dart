import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'glass_effect_screen.dart';
import 'theme_mode_screen.dart';

String _themeModeLabel(AppThemePreference preference) {
  return switch (preference) {
    AppThemePreference.system => 'System',
    AppThemePreference.light => 'Light',
    AppThemePreference.amoled => 'Dark (AMOLED)',
  };
}

/// Dedicated page for dynamic wallpaper colors, custom accents, and
/// vibrancy / saturation intensity.
class ThemeColorsScreen extends ConsumerStatefulWidget {
  const ThemeColorsScreen({super.key});

  @override
  ConsumerState<ThemeColorsScreen> createState() => _ThemeColorsScreenState();
}

class _ThemeColorsScreenState extends ConsumerState<ThemeColorsScreen> {
  late double _intensity;
  bool _sliderActive = false;

  @override
  void initState() {
    super.initState();
    _intensity = ref.read(themeControllerProvider).colorIntensity;
  }

  void _onIntensityChanged(double value) {
    setState(() {
      _intensity = value;
      _sliderActive = true;
    });
  }

  void _onIntensityChangeEnd(double value) {
    setState(() {
      _intensity = value;
      _sliderActive = false;
    });
    runThemeWrite(
      context,
      () => ref
          .read(themeControllerProvider.notifier)
          .setColorIntensity(value, persist: true),
    );
  }

  Future<void> _showCustomColorDialog() async {
    final color = await showDialog<Color>(
      context: context,
      builder: (_) => const _CustomColorDialog(),
    );

    if (color == null || !mounted) return;
    HapticFeedback.selectionClick();
    await runThemeWrite(
      context,
      () => ref
          .read(themeControllerProvider.notifier)
          .setCustomAccentColor(color),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeState = ref.watch(themeControllerProvider);
    final scheme = Theme.of(context).colorScheme;

    if (!_sliderActive && _intensity != themeState.colorIntensity) {
      _intensity = themeState.colorIntensity;
    }

    final intensityPercent = (_intensity * 100).round();

    return RouteScaffold(
      title: 'Accent & colors',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DynamicColorBuilder(
            builder: (lightDynamic, darkDynamic) {
              final brightness = Theme.of(context).brightness;
              return ThemeLivePreview(
                modeLabel: _themeModeLabel(themeState.preference),
                contrastPercent: (themeState.surfaceContrast * 100).round(),
                outlineThickness: themeState.outlineThickness,
                outlineOpacity: themeState.outlineOpacity,
                islandOutlineThickness: themeState.islandOutlineThickness,
                islandOutlineOpacity: themeState.islandOutlineOpacity,
                fabOutlineThickness: themeState.fabOutlineThickness,
                fabOutlineOpacity: themeState.fabOutlineOpacity,
                previewAccentColor: AppTheme.primaryFor(
                  brightness,
                  systemColorScheme: brightness == Brightness.dark
                      ? darkDynamic
                      : lightDynamic,
                  customAccentColor: themeState.customAccentColor,
                  useSystemColor: themeState.useSystemColor,
                  colorIntensity: _intensity,
                ),
              );
            },
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Accent color',
            children: [
              DynamicColorBuilder(
                builder: (lightDynamic, darkDynamic) {
                  final available = lightDynamic != null || darkDynamic != null;
                  return AppGroupedTile.toggle(
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: const Text('Match system wallpaper'),
                    subtitle: Text(
                      available
                          ? 'Extract dynamic colors from your device (Material You)'
                          : 'Not available on this device. Pick an accent below.',
                    ),
                    value: available && themeState.useSystemColor,
                    onChanged: available
                        ? (value) {
                            HapticFeedback.selectionClick();
                            runThemeWrite(
                              context,
                              () => ref
                                  .read(themeControllerProvider.notifier)
                                  .setUseSystemColor(value),
                            );
                          }
                        : null,
                  );
                },
              ),
              const GlassDivider(),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      themeState.useSystemColor
                          ? 'Choose a custom swatch below to override system wallpaper colors:'
                          : 'Select an accent color palette:',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final option in AppThemeAccents.options)
                          _AccentSwatch(
                            color: option.color,
                            name: option.name,
                            selected:
                                !themeState.useSystemColor &&
                                (themeState.customAccentColor?.toARGB32() ==
                                        option.color.toARGB32() ||
                                    (themeState.customAccentColor == null &&
                                        option.color ==
                                            AppThemeAccents.crimson)),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              runThemeWrite(
                                context,
                                () => ref
                                    .read(themeControllerProvider.notifier)
                                    .setCustomAccentColor(option.color),
                              );
                            },
                          ),
                        _CustomColorButton(onTap: _showCustomColorDialog),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Color intensity',
            children: [
              _ThemeSliderBlock(
                icon: Icons.tonality_rounded,
                title: 'Vibrancy & Saturation',
                subtitle: 'Control the punch and saturation of accent surfaces and highlights.',
                valueDisplay: '$intensityPercent%',
                value: _intensity.clamp(0.2, 1.8),
                min: 0.2,
                max: 1.8,
                divisions: 16,
                onChanged: _onIntensityChanged,
                onChangeEnd: _onIntensityChangeEnd,
                footer: Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _PresetChip(
                      label: 'Subtle (50%)',
                      selected: (_intensity - 0.5).abs() < 0.05,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onIntensityChangeEnd(0.5);
                      },
                    ),
                    _PresetChip(
                      label: 'Default (100%)',
                      selected: (_intensity - 1.0).abs() < 0.05,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onIntensityChangeEnd(1.0);
                      },
                    ),
                    _PresetChip(
                      label: 'Vibrant (150%)',
                      selected: (_intensity - 1.5).abs() < 0.05,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onIntensityChangeEnd(1.5);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Defaults',
            children: [
              AppGroupedTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Reset colors to default'),
                subtitle: const Text(
                  'Restore system wallpaper colors and 100% intensity',
                ),
                trailing: TextButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    runThemeWrite(
                      context,
                      () => ref
                          .read(themeControllerProvider.notifier)
                          .resetColorsToDefaults(),
                    );
                  },
                  child: const Text('Reset'),
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  runThemeWrite(
                    context,
                    () => ref
                        .read(themeControllerProvider.notifier)
                        .resetColorsToDefaults(),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}

/// Dedicated page for dark surface / card elevation contrast.
class ThemeSurfaceContrastScreen extends ConsumerStatefulWidget {
  const ThemeSurfaceContrastScreen({super.key});

  @override
  ConsumerState<ThemeSurfaceContrastScreen> createState() =>
      _ThemeSurfaceContrastScreenState();
}

class _ThemeSurfaceContrastScreenState
    extends ConsumerState<ThemeSurfaceContrastScreen> {
  late double _surfaceContrast;
  bool _sliderActive = false;

  @override
  void initState() {
    super.initState();
    _surfaceContrast = ref.read(themeControllerProvider).surfaceContrast;
  }

  void _onContrastChanged(double value) {
    setState(() {
      _surfaceContrast = value;
      _sliderActive = true;
    });
  }

  void _onContrastChangeEnd(double value) {
    setState(() {
      _surfaceContrast = value;
      _sliderActive = false;
    });
    runThemeWrite(
      context,
      () => ref
          .read(themeControllerProvider.notifier)
          .setSurfaceContrast(value, persist: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeState = ref.watch(themeControllerProvider);
    if (!_sliderActive && _surfaceContrast != themeState.surfaceContrast) {
      _surfaceContrast = themeState.surfaceContrast;
    }
    final contrastPercent = (_surfaceContrast * 100).round();

    return RouteScaffold(
      title: 'Surface contrast',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThemeLivePreview(
            modeLabel: _themeModeLabel(themeState.preference),
            contrastPercent: contrastPercent,
            outlineThickness: themeState.outlineThickness,
            outlineOpacity: themeState.outlineOpacity,
            islandOutlineThickness: themeState.islandOutlineThickness,
            islandOutlineOpacity: themeState.islandOutlineOpacity,
            fabOutlineThickness: themeState.fabOutlineThickness,
            fabOutlineOpacity: themeState.fabOutlineOpacity,
            previewCardColor: AppTheme.surfaceFor(
              Theme.of(context).brightness,
              _surfaceContrast,
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Dark surface contrast',
            children: [
              _ThemeSliderBlock(
                icon: Icons.contrast_rounded,
                title: 'Card & Surface Elevation',
                subtitle: _surfaceContrast == 0.0
                    ? 'Pure black (0%) · Cards match background seamlessly'
                    : 'Adjusts surface elevation and card contrast in Light and Dark modes.',
                valueDisplay: '$contrastPercent%',
                value: _surfaceContrast,
                min: 0.0,
                max: 1.8,
                divisions: 18,
                onChanged: _onContrastChanged,
                onChangeEnd: _onContrastChangeEnd,
                footer: Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _PresetChip(
                      label: 'Pure black (0%)',
                      selected: _surfaceContrast == 0.0,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onContrastChangeEnd(0.0);
                      },
                    ),
                    _PresetChip(
                      label: 'Subtle (60%)',
                      selected: (_surfaceContrast - 0.6).abs() < 0.05,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onContrastChangeEnd(0.6);
                      },
                    ),
                    _PresetChip(
                      label: 'Default (100%)',
                      selected: (_surfaceContrast - 1.0).abs() < 0.05,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onContrastChangeEnd(1.0);
                      },
                    ),
                    _PresetChip(
                      label: 'High (150%)',
                      selected: (_surfaceContrast - 1.5).abs() < 0.05,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _onContrastChangeEnd(1.5);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Defaults',
            children: [
              AppGroupedTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Reset surface contrast'),
                subtitle: const Text('Restore default 100% card elevation'),
                trailing: TextButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    _onContrastChangeEnd(1.0);
                  },
                  child: const Text('Reset'),
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  _onContrastChangeEnd(1.0);
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}

/// Dedicated page for card, island bar, and floating button outline settings.
class ThemeOutlinesScreen extends ConsumerStatefulWidget {
  const ThemeOutlinesScreen({super.key});

  @override
  ConsumerState<ThemeOutlinesScreen> createState() =>
      _ThemeOutlinesScreenState();
}

class _ThemeOutlinesScreenState extends ConsumerState<ThemeOutlinesScreen> {
  late double _outlineThickness;
  late double _outlineOpacity;
  late double _islandOutlineThickness;
  late double _islandOutlineOpacity;
  late double _fabOutlineThickness;
  late double _fabOutlineOpacity;
  bool _thicknessActive = false;
  bool _opacityActive = false;
  bool _islandThicknessActive = false;
  bool _islandOpacityActive = false;
  bool _fabThicknessActive = false;
  bool _fabOpacityActive = false;

  @override
  void initState() {
    super.initState();
    final theme = ref.read(themeControllerProvider);
    _outlineThickness = theme.outlineThickness;
    _outlineOpacity = theme.outlineOpacity;
    _islandOutlineThickness = theme.islandOutlineThickness;
    _islandOutlineOpacity = theme.islandOutlineOpacity;
    _fabOutlineThickness = theme.fabOutlineThickness;
    _fabOutlineOpacity = theme.fabOutlineOpacity;
  }

  void _setCardThickness(double value, {required bool persist}) {
    setState(() {
      _outlineThickness = value;
      _thicknessActive = !persist;
    });
    if (persist) {
      runThemeWrite(
        context,
        () => ref
            .read(themeControllerProvider.notifier)
            .setOutlineThickness(value, persist: true),
      );
    }
  }

  void _setCardOpacity(double value, {required bool persist}) {
    setState(() {
      _outlineOpacity = value;
      _opacityActive = !persist;
    });
    if (persist) {
      runThemeWrite(
        context,
        () => ref
            .read(themeControllerProvider.notifier)
            .setOutlineOpacity(value, persist: true),
      );
    }
  }

  void _setIslandThickness(double value, {required bool persist}) {
    setState(() {
      _islandOutlineThickness = value;
      _islandThicknessActive = !persist;
    });
    if (persist) {
      runThemeWrite(
        context,
        () => ref
            .read(themeControllerProvider.notifier)
            .setIslandOutlineThickness(value, persist: true),
      );
    }
  }

  void _setIslandOpacity(double value, {required bool persist}) {
    setState(() {
      _islandOutlineOpacity = value;
      _islandOpacityActive = !persist;
    });
    if (persist) {
      runThemeWrite(
        context,
        () => ref
            .read(themeControllerProvider.notifier)
            .setIslandOutlineOpacity(value, persist: true),
      );
    }
  }

  void _setFabThickness(double value, {required bool persist}) {
    setState(() {
      _fabOutlineThickness = value;
      _fabThicknessActive = !persist;
    });
    if (persist) {
      runThemeWrite(
        context,
        () => ref
            .read(themeControllerProvider.notifier)
            .setFabOutlineThickness(value, persist: true),
      );
    }
  }

  void _setFabOpacity(double value, {required bool persist}) {
    setState(() {
      _fabOutlineOpacity = value;
      _fabOpacityActive = !persist;
    });
    if (persist) {
      runThemeWrite(
        context,
        () => ref
            .read(themeControllerProvider.notifier)
            .setFabOutlineOpacity(value, persist: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeState = ref.watch(themeControllerProvider);

    if (!_thicknessActive && _outlineThickness != themeState.outlineThickness) {
      _outlineThickness = themeState.outlineThickness;
    }
    if (!_opacityActive && _outlineOpacity != themeState.outlineOpacity) {
      _outlineOpacity = themeState.outlineOpacity;
    }
    if (!_islandThicknessActive &&
        _islandOutlineThickness != themeState.islandOutlineThickness) {
      _islandOutlineThickness = themeState.islandOutlineThickness;
    }
    if (!_islandOpacityActive &&
        _islandOutlineOpacity != themeState.islandOutlineOpacity) {
      _islandOutlineOpacity = themeState.islandOutlineOpacity;
    }
    if (!_fabThicknessActive &&
        _fabOutlineThickness != themeState.fabOutlineThickness) {
      _fabOutlineThickness = themeState.fabOutlineThickness;
    }
    if (!_fabOpacityActive &&
        _fabOutlineOpacity != themeState.fabOutlineOpacity) {
      _fabOutlineOpacity = themeState.fabOutlineOpacity;
    }

    return RouteScaffold(
      title: 'Outlines & borders',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThemeLivePreview(
            modeLabel: _themeModeLabel(themeState.preference),
            contrastPercent: (themeState.surfaceContrast * 100).round(),
            outlineThickness: _outlineThickness,
            outlineOpacity: _outlineOpacity,
            islandOutlineThickness: _islandOutlineThickness,
            islandOutlineOpacity: _islandOutlineOpacity,
            fabOutlineThickness: _fabOutlineThickness,
            fabOutlineOpacity: _fabOutlineOpacity,
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Card & surface outlines',
            children: [
              _ThemeSliderBlock(
                icon: Icons.line_weight_rounded,
                title: 'Card outline thickness',
                subtitle: 'Border thickness for cards, list items, and surface containers.',
                valueDisplay: _outlineThickness == 0.0
                    ? 'Off'
                    : '${_outlineThickness.toStringAsFixed(1)} px',
                value: _outlineThickness,
                min: 0.0,
                max: 2.5,
                divisions: 20,
                onChanged: (v) => _setCardThickness(v, persist: false),
                onChangeEnd: (v) => _setCardThickness(v, persist: true),
              ),
              const GlassDivider(),
              _ThemeSliderBlock(
                icon: Icons.opacity_rounded,
                title: 'Card outline opacity & transparency',
                subtitle:
                    'Border visibility and transparency for cards and widgets.',
                valueDisplay: '${(_outlineOpacity * 100).round()}%',
                value: _outlineOpacity,
                min: 0.0,
                max: 1.0,
                divisions: 20,
                onChanged: (v) => _setCardOpacity(v, persist: false),
                onChangeEnd: (v) => _setCardOpacity(v, persist: true),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Island bar outline',
            children: [
              _ThemeSliderBlock(
                icon: Icons.dock_rounded,
                title: 'Island bar outline thickness',
                subtitle: 'Border thickness for the bottom floating island navigation capsule.',
                valueDisplay: _islandOutlineThickness == 0.0
                    ? 'Off'
                    : '${_islandOutlineThickness.toStringAsFixed(1)} px',
                value: _islandOutlineThickness,
                min: 0.0,
                max: 2.5,
                divisions: 20,
                onChanged: (v) => _setIslandThickness(v, persist: false),
                onChangeEnd: (v) => _setIslandThickness(v, persist: true),
              ),
              const GlassDivider(),
              _ThemeSliderBlock(
                icon: Icons.opacity_rounded,
                title: 'Island bar outline opacity',
                subtitle: 'Border visibility and transparency for the bottom island navigation bar.',
                valueDisplay: '${(_islandOutlineOpacity * 100).round()}%',
                value: _islandOutlineOpacity,
                min: 0.0,
                max: 1.0,
                divisions: 20,
                onChanged: (v) => _setIslandOpacity(v, persist: false),
                onChangeEnd: (v) => _setIslandOpacity(v, persist: true),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Floating button (FAB) outline',
            children: [
              _ThemeSliderBlock(
                icon: Icons.add_circle_outline_rounded,
                title: 'FAB outline thickness',
                subtitle:
                    'Border thickness for the primary floating action button.',
                valueDisplay: _fabOutlineThickness == 0.0
                    ? 'Off'
                    : '${_fabOutlineThickness.toStringAsFixed(1)} px',
                value: _fabOutlineThickness,
                min: 0.0,
                max: 2.5,
                divisions: 20,
                onChanged: (v) => _setFabThickness(v, persist: false),
                onChangeEnd: (v) => _setFabThickness(v, persist: true),
              ),
              const GlassDivider(),
              _ThemeSliderBlock(
                icon: Icons.opacity_rounded,
                title: 'FAB outline opacity',
                subtitle: 'Border visibility and transparency for the primary floating action button.',
                valueDisplay: '${(_fabOutlineOpacity * 100).round()}%',
                value: _fabOutlineOpacity,
                min: 0.0,
                max: 1.0,
                divisions: 20,
                onChanged: (v) => _setFabOpacity(v, persist: false),
                onChangeEnd: (v) => _setFabOpacity(v, persist: true),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          AppGroupedSection(
            header: 'Defaults',
            children: [
              AppGroupedTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Reset outlines to default'),
                subtitle: const Text(
                  'Restore 0.4 px card borders and turn off island/FAB outlines',
                ),
                trailing: TextButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    runThemeWrite(
                      context,
                      () => ref
                          .read(themeControllerProvider.notifier)
                          .resetOutlinesToDefaults(),
                    );
                  },
                  child: const Text('Reset'),
                ),
                onTap: () {
                  HapticFeedback.selectionClick();
                  runThemeWrite(
                    context,
                    () => ref
                        .read(themeControllerProvider.notifier)
                        .resetOutlinesToDefaults(),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}

/// Dedicated page for glass lens refraction strength and rim sheen / specular
/// highlights, split cleanly out of [GlassEffectScreen].
class ThemeLensScreen extends ConsumerStatefulWidget {
  const ThemeLensScreen({super.key});

  @override
  ConsumerState<ThemeLensScreen> createState() => _ThemeLensScreenState();
}

class _ThemeLensScreenState extends ConsumerState<ThemeLensScreen> {
  bool _sliderActive = false;
  GlassComponentTarget _selectedTarget = GlassComponentTarget.islandBar;
  late double _refractionLevel;
  late double _specularOpacity;

  @override
  void initState() {
    super.initState();
    final optics = ref
        .read(ledgerProvider)
        .preferences
        .opticsFor(_selectedTarget);
    _refractionLevel = optics.refractionLevel;
    _specularOpacity = optics.specularOpacity;
  }

  @override
  void dispose() {
    super.dispose();
  }

  void _switchTarget(GlassComponentTarget target) {
    if (target == _selectedTarget) return;
    HapticFeedback.selectionClick();
    final optics = ref.read(ledgerProvider).preferences.opticsFor(target);
    setState(() {
      _selectedTarget = target;
      _refractionLevel = optics.refractionLevel;
      _specularOpacity = optics.specularOpacity;
    });
  }

  void _commitImmediately() {
    _sliderActive = false;
    ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (live) => live.withComponentOptics(
            _selectedTarget,
            refractionLevel: _refractionLevel,
            specularOpacity: _specularOpacity,
          ),
        );
  }

  void _updateLens({double? refractionLevel, double? specularOpacity}) {
    setState(() {
      _sliderActive = true;
      if (refractionLevel != null) _refractionLevel = refractionLevel;
      if (specularOpacity != null) _specularOpacity = specularOpacity;
    });
  }

  void _applyToAllSurfaces() {
    HapticFeedback.mediumImpact();
    ref.read(ledgerProvider.notifier).updatePreferencesWith((live) {
      var updated = live;
      for (final target in GlassComponentTarget.values) {
        updated = updated.withComponentOptics(
          target,
          refractionLevel: _refractionLevel,
          specularOpacity: _specularOpacity,
        );
      }
      return updated;
    });
  }

  void _resetTargetLens() {
    HapticFeedback.mediumImpact();
    final defaults = GlassComponentOptics.defaultFor(_selectedTarget);
    setState(() {
      _refractionLevel = defaults.refractionLevel;
      _specularOpacity = defaults.specularOpacity;
    });
    ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (live) => live.withComponentOptics(
            _selectedTarget,
            refractionLevel: defaults.refractionLevel,
            specularOpacity: defaults.specularOpacity,
          ),
        );
  }

  Future<void> _confirmResetAllLens() async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Reset all lens settings?',
      message:
          'Refraction and rim sheen return to their defaults for every glass '
          'surface.',
      confirmLabel: 'Reset all',
      destructive: true,
      icon: Icons.refresh_rounded,
      confirmKey: const Key('lens-reset-all-confirm'),
    );
    if (!confirmed || !mounted) return;
    _resetAllLens();
  }

  void _resetAllLens() {
    HapticFeedback.heavyImpact();
    ref.read(ledgerProvider.notifier).updatePreferencesWith((live) {
      var updated = live;
      for (final target in GlassComponentTarget.values) {
        final defaults = GlassComponentOptics.defaultFor(target);
        updated = updated.withComponentOptics(
          target,
          refractionLevel: defaults.refractionLevel,
          specularOpacity: defaults.specularOpacity,
        );
      }
      return updated;
    });
    final defaults = GlassComponentOptics.defaultFor(_selectedTarget);
    setState(() {
      _refractionLevel = defaults.refractionLevel;
      _specularOpacity = defaults.specularOpacity;
    });
  }

  @override
  Widget build(BuildContext context) {
    final liveOptics = ref.watch(
      ledgerProvider.select((s) => s.preferences.opticsFor(_selectedTarget)),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;

    if (!_sliderActive) {
      if ((liveOptics.refractionLevel - _refractionLevel).abs() > 0.001 ||
          (liveOptics.specularOpacity - _specularOpacity).abs() > 0.001) {
        _refractionLevel = liveOptics.refractionLevel;
        _specularOpacity = liveOptics.specularOpacity;
      }
    }

    final resolvedFinish = buildResolvedGlassFinish(
      finish: liveOptics.finish,
      isDark: isDark,
      blur: liveOptics.blur,
      backgroundOpacity: liveOptics.backgroundOpacity,
      refractionLevel: _refractionLevel,
      specularOpacity: _specularOpacity,
    );

    return RouteScaffold(
      title: 'Lens & specular',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GlassComponentSelector(
                selectedTarget: _selectedTarget,
                onSelected: _switchTarget,
              ),
              const SizedBox(height: AppSpacing.md),

              LiveGlassPreview(
                target: _selectedTarget,
                finish: resolvedFinish,
                finishPref: liveOptics.finish,
                blur: liveOptics.blur,
                backgroundOpacity: liveOptics.backgroundOpacity,
                refractionLevel: _refractionLevel,
                specularOpacity: _specularOpacity,
                isDark: isDark,
                scheme: scheme,
              ),
              const SizedBox(height: AppSpacing.lg),

              AppGroupedSection(
                header: '${_selectedTarget.label} Lens Optics',
                children: [
                  GlassOpticsSliderTile(
                    icon: Icons.lens_blur_rounded,
                    title: 'Refraction Strength',
                    subtitle: 'Lens distortion curvature across glass surfaces',
                    valueDisplay: '${_refractionLevel.toStringAsFixed(2)}x',
                    value: _refractionLevel,
                    min: GlassOpticRanges.refractionLevel.min,
                    max: GlassOpticRanges.refractionLevel.max,
                    divisions: 40,
                    onChanged: (val) => _updateLens(refractionLevel: val),
                    onChangeEnd: (_) => _commitImmediately(),
                  ),
                  const GlassDivider(),
                  GlassOpticsSliderTile(
                    icon: Icons.auto_awesome_rounded,
                    title: 'Rim Sheen / Specular',
                    subtitle: 'Luminous highlights along outer glass edges',
                    valueDisplay: '${(_specularOpacity * 100).toInt()}%',
                    value: _specularOpacity,
                    min: GlassOpticRanges.specularOpacity.min,
                    max: GlassOpticRanges.specularOpacity.max,
                    divisions: 50,
                    onChanged: (val) => _updateLens(specularOpacity: val),
                    onChangeEnd: (_) => _commitImmediately(),
                  ),
                  const GlassDivider(),
                  AppGroupedTile(
                    leading: const Icon(Icons.done_all_rounded),
                    title: const Text('Apply to all surfaces'),
                    subtitle: const Text(
                      'Copy this refraction and rim sheen to island bar, FAB, dropdowns, toolbars & cards',
                    ),
                    trailing: TextButton(
                      onPressed: _applyToAllSurfaces,
                      child: const Text('Apply'),
                    ),
                    onTap: _applyToAllSurfaces,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),

              AppGroupedSection(
                header: 'Defaults',
                children: [
                  AppGroupedTile(
                    leading: const Icon(Icons.restart_alt_rounded),
                    title: Text('Reset ${_selectedTarget.label} lens'),
                    subtitle: Text(
                      'Restore default refraction and rim sheen for ${_selectedTarget.label.toLowerCase()}',
                    ),
                    trailing: TextButton(
                      onPressed: _resetTargetLens,
                      child: const Text('Reset'),
                    ),
                    onTap: _resetTargetLens,
                  ),
                  const GlassDivider(),
                  AppGroupedTile(
                    leading: const Icon(Icons.refresh_rounded),
                    title: const Text('Reset all lens settings'),
                    subtitle: const Text(
                      'Restore factory lens defaults for all glass surfaces',
                    ),
                    trailing: TextButton(
                      style: AppButtonStyles.destructiveText(context),
                      onPressed: _confirmResetAllLens,
                      child: const Text('Reset all'),
                    ),
                    onTap: _confirmResetAllLens,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxl),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeSliderBlock extends StatelessWidget {
  const _ThemeSliderBlock({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.valueDisplay,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    required this.onChangeEnd,
    this.footer,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String valueDisplay;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: scheme.primary),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxxs,
                ),
                decoration: BoxDecoration(
                  color: scheme.primary.withAlphaFactor(0.16),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: scheme.primary.withAlphaFactor(0.35),
                  ),
                ),
                child: Text(
                  valueDisplay,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: scheme.primary,
              inactiveTrackColor: scheme.primary.withAlphaFactor(0.20),
              thumbColor: scheme.primary,
              overlayColor: scheme.primary.withAlphaFactor(0.15),
              trackHeight: 4,
            ),
            child: Semantics(
              label: title,
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: divisions,
                semanticFormatterCallback: (_) => valueDisplay,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
          if (footer != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            footer!,
          ],
        ],
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.color,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final checkColor = color.computeLuminance() > 0.179
        ? Colors.black
        : Colors.white;
    final ringColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    return Tooltip(
      message: name,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? ringColor : Colors.transparent,
                  width: selected ? 3.0 : 1.0,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: color.withAlphaFactor(0.40),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: selected
                  ? Icon(Icons.check_rounded, color: checkColor, size: 22)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomColorButton extends StatelessWidget {
  const _CustomColorButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: 'Custom hex color',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.surfaceContainerHighest,
                border: Border.all(color: scheme.outlineVariant, width: 1.5),
              ),
              child: Icon(
                Icons.colorize_rounded,
                size: 20,
                color: scheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          widthFactor: 1.0,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primary.withAlphaFactor(0.18)
                  : scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: Border.all(
                color: selected
                    ? scheme.primary
                    : scheme.outlineVariant.withAlphaFactor(0.5),
                width: selected ? 1.4 : 1.0,
              ),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog();

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  static final _hex6 = RegExp(r'^[0-9a-fA-F]{6}$');
  final _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Custom accent color'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter a 6-digit hexadecimal color code (e.g. 007AFF or FA233B):',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 7,
            decoration: InputDecoration(
              prefixText: '#',
              hintText: 'FA233B',
              errorText: _errorText,
            ),
            onChanged: (val) {
              final clean = val.replaceAll('#', '').trim();
              if (clean.length == 6) {
                setState(
                  () => _errorText = _hex6.hasMatch(clean)
                      ? null
                      : 'Invalid hex color',
                );
              } else if (_errorText != null) {
                setState(() => _errorText = null);
              }
            },
          ),
        ],
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final clean = _controller.text.replaceAll('#', '').trim();
            if (_hex6.hasMatch(clean)) {
              final parsed = int.parse(clean, radix: 16);
              final r = (parsed >> 16) & 0xFF;
              final g = (parsed >> 8) & 0xFF;
              final b = parsed & 0xFF;
              Navigator.of(context).pop(Color.fromARGB(255, r, g, b));
            } else {
              setState(() => _errorText = 'Enter 6 hex characters');
            }
          },
          child: const Text('Apply'),
        ),
      ]),
    );
  }
}
