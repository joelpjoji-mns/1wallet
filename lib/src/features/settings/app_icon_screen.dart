import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'app_icon_catalog.dart';

class AppIconScreen extends ConsumerStatefulWidget {
  const AppIconScreen({super.key});

  @override
  ConsumerState<AppIconScreen> createState() => _AppIconScreenState();
}

class _AppIconScreenState extends ConsumerState<AppIconScreen> {
  String _selectedId = kDefaultAppIconId;
  bool _applying = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _loadSelection();
  }

  Future<void> _loadSelection() async {
    final prefs = ref.read(sharedPreferencesProvider);
    var current = prefs.getString(kAppIconStorageKey) ?? kDefaultAppIconId;
    final nativeId = await getActiveAndroidAppIconId();
    if (nativeId != null && nativeId.isNotEmpty) {
      current = nativeId;
    }
    if (!mounted) return;
    setState(() => _selectedId = findAppIconOption(current).id);
  }

  Future<void> _selectIcon(AppIconOption option) async {
    if (_applying || option.id == _selectedId) return;
    setState(() => _applying = true);
    try {
      final applied = await setAndroidAppIconId(option.id);
      if (!applied) {
        if (!mounted) return;
        await showAppConfirmDialog(
          context,
          title: 'Could not change icon',
          message: 'Could not change the app icon on this device.',
          confirmLabel: 'OK',
          cancelLabel: 'Close',
          icon: Icons.error_outline_rounded,
        );
        return;
      }
      await ref
          .read(sharedPreferencesProvider)
          .setString(kAppIconStorageKey, option.id);
      if (!mounted) return;
      setState(() => _selectedId = option.id);
      await showAppConfirmDialog(
        context,
        title: 'App icon updated',
        message: _isAndroid
            ? '${option.label} is selected. Return to your home screen or restart the app to see the new icon.'
            : '${option.label} saved. Launcher icon switching applies on Android.',
        confirmLabel: 'OK',
        cancelLabel: 'Close',
        icon: Icons.check_circle_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = findAppIconOption(_selectedId);

    return RouteScaffold(
      title: 'App icon',
      actions: [
        if (_selectedId != kDefaultAppIconId)
          HeaderIconButton(
            icon: Icons.restart_alt_rounded,
            semanticLabel: 'Reset icon',
            tooltip: 'Reset to default icon',
            onPressed: _applying
                ? null
                : () => _selectIcon(findAppIconOption(kDefaultAppIconId)),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPanel(
            glass: true,
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  child: Image.asset(
                    active.assetPath,
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.apps_rounded, size: 32),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        active.label,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${kAppIconOptions.length} icons · Restart or go home to apply',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final crossAxisCount = width >= 520
                  ? 5
                  : width >= 340
                  ? 4
                  : 3;
              return GridView.builder(
                shrinkWrap: true,
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: kAppIconOptions.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  crossAxisSpacing: AppSpacing.sm,
                  mainAxisSpacing: AppSpacing.md,
                  childAspectRatio: 0.78,
                ),
                itemBuilder: (context, index) {
                  final option = kAppIconOptions[index];
                  final selected = option.id == _selectedId;
                  return Semantics(
                    button: true,
                    selected: selected,
                    label: '${option.label} app icon',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      onTap: _applying ? null : () => _selectIcon(option),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 4,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AspectRatio(
                              aspectRatio: 1,
                              child: Stack(
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.lg,
                                      ),
                                      border: Border.all(
                                        color: selected
                                            ? scheme.primary
                                            : scheme.outlineVariant.withValues(
                                                alpha: 0.35,
                                              ),
                                        width: selected ? 2.5 : 1,
                                      ),
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                      child: Image.asset(
                                        option.assetPath,
                                        width: double.infinity,
                                        height: double.infinity,
                                        fit: BoxFit.cover,
                                        cacheWidth: 192,
                                        cacheHeight: 192,
                                        errorBuilder: (_, _, _) => ColoredBox(
                                          color: scheme.surfaceContainerHigh,
                                          child: const Icon(
                                            Icons.apps_rounded,
                                            size: 24,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (selected)
                                    Positioned(
                                      right: 4,
                                      bottom: 4,
                                      child: Container(
                                        width: 20,
                                        height: 20,
                                        decoration: BoxDecoration(
                                          color: scheme.primary,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: scheme.surface,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.check_rounded,
                                          size: 13,
                                          color: scheme.onPrimary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              option.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
