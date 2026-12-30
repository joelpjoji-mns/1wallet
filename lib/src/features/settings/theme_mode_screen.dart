import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'glass_effect_screen.dart';
import 'theme_subpages.dart';

/// Hub screen for all appearance & theme customization.
///
/// Keeps the top-level page focused and slider-free: choose the theme mode
/// directly here, and jump into a dedicated page for each slider-based config
/// (colors & intensity, surface contrast, outlines, glass blur/opacity, and
/// lens refraction/specular).

/// Awaits a theme setting write. The controller already rolled the change
/// back when saving failed, so tell the user instead of letting the error
/// escape as an uncaught async exception.
Future<void> runThemeWrite(
  BuildContext context,
  Future<void> Function() write,
) async {
  try {
    await write();
  } catch (error) {
    debugPrint('Theme setting was not saved: $error');
    if (!context.mounted) return;
    await showAppConfirmDialog(
      context,
      title: "Couldn't save theme setting",
      message:
          'The change was undone because it could not be saved on this '
          'device. Please try again.',
      confirmLabel: 'OK',
      showCancel: false,
      icon: Icons.error_outline_rounded,
    );
  }
}

class ThemeModeScreen extends ConsumerWidget {
  const ThemeModeScreen({super.key});

  void _open(BuildContext context, String route, Widget fallback) {
    if (GoRouter.maybeOf(context) != null) {
      context.push(route);
    } else {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => fallback));
    }
  }

  void _resetGlassAndLens(WidgetRef ref) {
    HapticFeedback.mediumImpact();
    ref.read(ledgerProvider.notifier).updatePreferencesWith((live) {
      var updated = live;
      for (final target in GlassComponentTarget.values) {
        updated = updated.resetComponentOptics(target);
      }
      return updated;
    });
  }

  Future<void> _confirmResetTheme(BuildContext context, WidgetRef ref) async {
    HapticFeedback.selectionClick();
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Reset theme settings?',
      message:
          'Theme mode, accent colors, intensity, surface contrast, and '
          'outlines return to their defaults.',
      confirmLabel: 'Reset',
      destructive: true,
      icon: Icons.restart_alt_rounded,
      confirmKey: const Key('theme-reset-defaults-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    HapticFeedback.mediumImpact();
    await runThemeWrite(
      context,
      () => ref.read(themeControllerProvider.notifier).resetToDefaults(),
    );
  }

  Future<void> _confirmResetGlassAndLens(
    BuildContext context,
    WidgetRef ref,
  ) async {
    HapticFeedback.selectionClick();
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Reset glass & lens settings?',
      message:
          'Finish, blur, opacity, refraction, and rim sheen return to their '
          'defaults for every component.',
      confirmLabel: 'Reset',
      destructive: true,
      icon: Icons.refresh_rounded,
      confirmKey: const Key('theme-reset-glass-confirm'),
    );
    if (!confirmed || !context.mounted) return;
    _resetGlassAndLens(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeState = ref.watch(themeControllerProvider);
    final prefs = ref.watch(ledgerProvider.select((s) => s.preferences));

    final modeLabel = switch (themeState.preference) {
      AppThemePreference.system => 'System',
      AppThemePreference.light => 'Light',
      AppThemePreference.amoled => 'Dark (AMOLED)',
    };

    final intensityPercent = (themeState.colorIntensity * 100).round();
    final contrastPercent = (themeState.surfaceContrast * 100).round();
    final islandOptics = prefs.opticsFor(GlassComponentTarget.islandBar);

    return RouteScaffold(
      title: 'Theme',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThemeLivePreview(
            modeLabel: modeLabel,
            contrastPercent: contrastPercent,
            outlineThickness: themeState.outlineThickness,
            outlineOpacity: themeState.outlineOpacity,
            islandOutlineThickness: themeState.islandOutlineThickness,
            islandOutlineOpacity: themeState.islandOutlineOpacity,
            fabOutlineThickness: themeState.fabOutlineThickness,
            fabOutlineOpacity: themeState.fabOutlineOpacity,
          ),
          const SizedBox(height: AppSpacing.md),

          // ── Theme Mode ──
          AppGroupedSection(
            header: 'Theme mode',
            children: [
              _ModeTile(
                icon: Icons.brightness_auto_outlined,
                title: 'System',
                subtitle: 'Match device dark or light mode setting',
                selected: themeState.preference == AppThemePreference.system,
                onTap: () {
                  HapticFeedback.selectionClick();
                  runThemeWrite(
                    context,
                    () => ref
                        .read(themeControllerProvider.notifier)
                        .setPreference(AppThemePreference.system),
                  );
                },
              ),
              const GlassDivider(),
              _ModeTile(
                icon: Icons.light_mode_outlined,
                title: 'Light',
                subtitle: 'Crisp, high-clarity Material 3 surfaces',
                selected: themeState.preference == AppThemePreference.light,
                onTap: () {
                  HapticFeedback.selectionClick();
                  runThemeWrite(
                    context,
                    () => ref
                        .read(themeControllerProvider.notifier)
                        .setPreference(AppThemePreference.light),
                  );
                },
              ),
              const GlassDivider(),
              _ModeTile(
                icon: Icons.dark_mode_outlined,
                title: 'Dark (AMOLED)',
                subtitle:
                    'Pitch-black OLED surfaces for maximum battery saving',
                selected: themeState.preference == AppThemePreference.amoled,
                onTap: () {
                  HapticFeedback.selectionClick();
                  runThemeWrite(
                    context,
                    () => ref
                        .read(themeControllerProvider.notifier)
                        .setPreference(AppThemePreference.amoled),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          // ── Customize (one page per config) ──
          AppGroupedSection(
            header: 'Customize',
            children: [
              AppGroupedTile(
                key: const Key('theme-colors-tile'),
                leading: const Icon(Icons.color_lens_outlined),
                title: const Text('Accent & colors'),
                subtitle: Text(
                  themeState.useSystemColor
                      ? 'System wallpaper · $intensityPercent% intensity'
                      : 'Custom accent · $intensityPercent% intensity',
                ),
                showChevron: true,
                onTap: () => _open(
                  context,
                  '/settings/theme/colors',
                  const ThemeColorsScreen(),
                ),
              ),
              const GlassDivider(),
              AppGroupedTile(
                key: const Key('theme-surfaces-tile'),
                leading: const Icon(Icons.contrast_rounded),
                title: const Text('Surface contrast'),
                subtitle: Text(
                  contrastPercent == 0
                      ? 'Pure black in dark mode · Flat cards'
                      : '$contrastPercent% card contrast',
                ),
                showChevron: true,
                onTap: () => _open(
                  context,
                  '/settings/theme/surfaces',
                  const ThemeSurfaceContrastScreen(),
                ),
              ),
              const GlassDivider(),
              AppGroupedTile(
                key: const Key('theme-outlines-tile'),
                leading: const Icon(Icons.border_outer_rounded),
                title: const Text('Outlines & borders'),
                subtitle: Text(
                  'Cards ${themeState.outlineThickness == 0 ? 'off' : '${themeState.outlineThickness.toStringAsFixed(1)} px'}'
                  ' · Island ${themeState.islandOutlineThickness == 0 ? 'off' : '${themeState.islandOutlineThickness.toStringAsFixed(1)} px'}'
                  ' · FAB ${themeState.fabOutlineThickness == 0 ? 'off' : '${themeState.fabOutlineThickness.toStringAsFixed(1)} px'}',
                ),
                showChevron: true,
                onTap: () => _open(
                  context,
                  '/settings/theme/outlines',
                  const ThemeOutlinesScreen(),
                ),
              ),
              const GlassDivider(),
              AppGroupedTile(
                key: const Key('theme-glass-tile'),
                leading: const Icon(Icons.opacity_outlined),
                title: const Text('Glass effect'),
                subtitle: Text(
                  '${islandOptics.finish.label} · ${islandOptics.blur.toStringAsFixed(0)} px blur · ${(islandOptics.backgroundOpacity * 100).round()}% opacity',
                ),
                showChevron: true,
                onTap: () => _open(
                  context,
                  '/settings/glass',
                  const GlassEffectScreen(),
                ),
              ),
              const GlassDivider(),
              AppGroupedTile(
                key: const Key('theme-lens-tile'),
                leading: const Icon(Icons.lens_blur_rounded),
                title: const Text('Lens & specular'),
                subtitle: Text(
                  '${islandOptics.refractionLevel.toStringAsFixed(2)}x refraction · ${(islandOptics.specularOpacity * 100).round()}% rim sheen',
                ),
                showChevron: true,
                onTap: () => _open(
                  context,
                  '/settings/theme/lens',
                  const ThemeLensScreen(),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          // ── Defaults ──
          AppGroupedSection(
            header: 'Defaults',
            children: [
              AppGroupedTile(
                key: const Key('theme-reset-defaults-tile'),
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Reset theme settings'),
                subtitle: const Text(
                  'Restore Dark (AMOLED), system colors, 100% intensity, and default outlines',
                ),
                trailing: TextButton(
                  style: AppButtonStyles.destructiveText(context),
                  onPressed: () => _confirmResetTheme(context, ref),
                  child: const Text('Reset'),
                ),
                onTap: () => _confirmResetTheme(context, ref),
              ),
              const GlassDivider(),
              AppGroupedTile(
                key: const Key('theme-reset-glass-tile'),
                leading: const Icon(Icons.refresh_rounded),
                title: const Text('Reset glass & lens settings'),
                subtitle: const Text(
                  'Restore default finish, blur, opacity, refraction, and rim sheen',
                ),
                trailing: TextButton(
                  style: AppButtonStyles.destructiveText(context),
                  onPressed: () => _confirmResetGlassAndLens(context, ref),
                  child: const Text('Reset'),
                ),
                onTap: () => _confirmResetGlassAndLens(context, ref),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return AppGroupedTile(
      leading: Icon(
        icon,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      subtitle: Text(subtitle),
      trailing: selected
          ? Icon(Icons.check_rounded, color: scheme.primary)
          : null,
      onTap: onTap,
    );
  }
}

/// Shared live preview card showing active theme mode, contrast, outlines,
/// mini island bar, and floating action button.
class ThemeLivePreview extends StatelessWidget {
  const ThemeLivePreview({
    required this.modeLabel,
    required this.contrastPercent,
    required this.outlineThickness,
    required this.outlineOpacity,
    required this.islandOutlineThickness,
    required this.islandOutlineOpacity,
    required this.fabOutlineThickness,
    required this.fabOutlineOpacity,
    this.previewAccentColor,
    this.previewCardColor,
    super.key,
  });

  final String modeLabel;
  final int contrastPercent;
  final double outlineThickness;
  final double outlineOpacity;
  final double islandOutlineThickness;
  final double islandOutlineOpacity;
  final double fabOutlineThickness;
  final double fabOutlineOpacity;
  final Color? previewAccentColor;
  final Color? previewCardColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accent = previewAccentColor ?? scheme.primary;
    final customBorderColor = (isDark ? Colors.white : Colors.black)
        .withAlphaFactor(
          (outlineOpacity * (isDark ? 1.0 : 0.45)).clamp(0.0, 1.0),
        );
    final islandBorderColor = (isDark ? Colors.white : Colors.black)
        .withAlphaFactor((islandOutlineOpacity * 0.45).clamp(0.0, 1.0));
    final fabBorderColor = accent.withAlphaFactor(
      (fabOutlineOpacity * (isDark ? 0.40 : 0.80)).clamp(0.0, 1.0),
    );

    return Semantics(
      label: 'Theme live preview, $modeLabel mode, $contrastPercent% contrast',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: previewCardColor ?? theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: Border.all(color: accent.withAlphaFactor(0.30), width: 1.4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                Text(
                  'Live Preview',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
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
                  ),
                  child: Text(
                    '$modeLabel · $contrastPercent% Depth · ${outlineThickness.toStringAsFixed(1)}px Border',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),

            // Mini account balance card (using actual surfaceContainerLow)
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadii.lg),
                border: outlineThickness > 0
                    ? Border.all(
                        color: customBorderColor,
                        width: outlineThickness,
                      )
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [
                      Text(
                        'Total Balance',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                          vertical: AppSpacing.xxxs,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withAlphaFactor(0.20),
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.trending_up_rounded,
                              size: 14,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: AppSpacing.xxs),
                            Text(
                              '+12.4%',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '\$12,450.00',
                      maxLines: 1,
                      softWrap: false,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),

            // Component & Island Bar live preview strip
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh.withAlphaFactor(
                        isDark ? 0.35 : 0.65,
                      ),
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      border:
                          (islandOutlineThickness > 0 &&
                              islandOutlineOpacity > 0)
                          ? Border.all(
                              color: islandBorderColor,
                              width: islandOutlineThickness,
                            )
                          : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        Icon(
                          Icons.home_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        Icon(
                          Icons.receipt_long_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        Icon(
                          Icons.calendar_month_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        Icon(
                          Icons.wallet_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary,
                    border: (fabOutlineThickness > 0 && fabOutlineOpacity > 0)
                        ? Border.all(
                            color: fabBorderColor,
                            width: fabOutlineThickness,
                          )
                        : null,
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withAlphaFactor(0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.add_rounded,
                    color: scheme.onPrimary,
                    size: 24,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
