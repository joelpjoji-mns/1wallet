import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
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
    final preset = ref.watch(appearancePresetProvider);
    final scheme = Theme.of(context).colorScheme;

    if (!_sliderActive && _intensity != themeState.colorIntensity) {
      _intensity = themeState.colorIntensity;
    }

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
                preset: preset,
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
                format: (value) => '${(value * 100).round()}%',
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

class _ThemeSliderBlock extends StatelessWidget {
  const _ThemeSliderBlock({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.format,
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

  /// Text for a slider value, shown in the badge and read by screen readers
  /// for the current, next and previous steps.
  final String Function(double value) format;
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
                  format(value.clamp(min, max)),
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
            // Merged so the slider node itself carries the title.
            child: MergeSemantics(
              child: Semantics(
                label: title,
                child: Slider(
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: divisions,
                  semanticFormatterCallback: format,
                  onChanged: onChanged,
                  onChangeEnd: onChangeEnd,
                ),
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
