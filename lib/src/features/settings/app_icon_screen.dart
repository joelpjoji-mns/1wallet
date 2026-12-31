import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../offline_mode/offline_mode_controller.dart';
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
    if (ref.read(offlineModeControllerProvider).isBusy) {
      await showAppConfirmDialog(
        context,
        title: 'Finish account sync first',
        message: 'Wait for your Google wallet setup to finish before restarting 1Wallet to change the app icon.',
        confirmLabel: 'OK',
        showCancel: false,
        icon: Icons.info_outline_rounded,
      );
      return;
    }

    if (_isAndroid) {
      final confirmed = await showAppConfirmDialog(
        context,
        title: 'Change app icon?',
        message:
            '${option.label} will replace your current 1Wallet launcher icon. '
            'Tap OK to apply it and restart 1Wallet.',
        confirmLabel: 'OK',
        cancelLabel: 'Cancel',
        icon: Icons.apps_rounded,
      );
      if (!confirmed || !mounted) return;
    }

    setState(() => _applying = true);
    final prefs = ref.read(sharedPreferencesProvider);
    final previousId = _selectedId;
    final previousStoredId = prefs.getString(kAppIconStorageKey);
    try {
      if (_isAndroid) {
        try {
          await ref.read(ledgerProvider.notifier).flushPendingWrites();
        } catch (error) {
          if (kDebugMode) {
            debugPrint(
              'Pending ledger flush before icon change failed: ${error.runtimeType}',
            );
          }
          // Never block icon change if flush fails; persisted ledger stays intact.
        }
      }
      // Save before calling native so an immediate launcher kill leaves prefs consistent.
      if (!await prefs.setString(kAppIconStorageKey, option.id)) {
        throw StateError('Could not persist the selected app icon.');
      }
      final applied = await setAndroidAppIconId(option.id, restart: _isAndroid);
      if (!applied) {
        final restored = previousStoredId == null
            ? await prefs.remove(kAppIconStorageKey)
            : await prefs.setString(kAppIconStorageKey, previousStoredId);
        if (!restored && kDebugMode) {
          debugPrint('Could not roll back app icon preference.');
        }
        if (!mounted) return;
        setState(() => _selectedId = previousId);
        await showAppConfirmDialog(
          context,
          title: 'Could not change icon',
          message: 'Could not change the app icon on this device.',
          confirmLabel: 'OK',
          showCancel: false,
          icon: Icons.error_outline_rounded,
        );
        return;
      }
      if (!mounted) return;
      setState(() => _selectedId = option.id);
      if (!_isAndroid) {
        await showAppConfirmDialog(
          context,
          title: 'App icon updated',
          message:
              '${option.label} saved. Launcher icon switching and restart apply on Android.',
          confirmLabel: 'OK',
          showCancel: false,
          icon: Icons.check_circle_outline_rounded,
        );
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = findAppIconOption(_selectedId);

    final canPop =
        Navigator.of(context).canPop() ||
        (GoRouter.maybeOf(context)?.canPop() ?? false);
    final router = GoRouter.maybeOf(context);

    return RouteScaffold(
      title: 'App icon',
      leading: canPop
          ? null
          : AppBackAction(
              onPressed: () {
                if (router != null) {
                  router.go('/settings');
                } else {
                  Navigator.of(context).maybePop();
                }
              },
            ),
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
          AppGroupedSection(
            header: 'Current icon',
            children: [
              AppGroupedTile(
                leading: SizedBox(
                  width: 40,
                  height: 40,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: Image.asset(
                      active.assetPath,
                      width: 40,
                      height: 40,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: scheme.surfaceContainerHigh,
                        child: Icon(
                          Icons.apps_rounded,
                          size: 24,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                title: Text(active.label),
                subtitle: Text(
                  _isAndroid
                      ? 'Return home or restart after switching to apply.'
                      : 'Launcher icon switching applies on Android.',
                ),
              ),
            ],
          ),
          const Gap(AppSpacing.md),
          SectionCard(
            title: 'Choose an icon',
            subtitle:
                '${kAppIconOptions.length} icons · Tap any design to switch',
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final crossAxisCount = width >= 520
                    ? 5
                    : width >= 300
                    ? 4
                    : 3;
                final unselectedBorderWidth = AppSurfaces.panelBorderWidth(
                  context,
                );
                final unselectedBorderColor = AppSurfaces.panelBorderColor(
                  context,
                );
                final cellWidth =
                    (width - AppSpacing.xs * (crossAxisCount - 1)) /
                    crossAxisCount;
                final labelStyle = theme.textTheme.labelSmall;
                final labelHeight =
                    MediaQuery.textScalerOf(context).scale(
                      (labelStyle?.fontSize ?? 11) *
                          (labelStyle?.height ?? 1.4),
                    ) +
                    4;
                final tileExtent = (cellWidth - 4) + 6 + labelHeight + 8;
                return GridView.builder(
                  shrinkWrap: true,
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: kAppIconOptions.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: AppSpacing.xs,
                    mainAxisSpacing: AppSpacing.sm,
                    mainAxisExtent: tileExtent,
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
                                      duration: const Duration(
                                        milliseconds: 160,
                                      ),
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                        color: selected
                                            ? scheme.primary.withValues(
                                                alpha: 0.12,
                                              )
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.md,
                                        ),
                                        border: selected
                                            ? Border.all(
                                                color: scheme.primary,
                                                width: 2,
                                              )
                                            : (unselectedBorderWidth > 0
                                                  ? Border.all(
                                                      color:
                                                          unselectedBorderColor,
                                                      width:
                                                          unselectedBorderWidth,
                                                    )
                                                  : null),
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.sm,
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
                                            child: Icon(
                                              Icons.apps_rounded,
                                              size: 24,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (selected)
                                      Positioned(
                                        right: 2,
                                        bottom: 2,
                                        child: Container(
                                          width: 18,
                                          height: 18,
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
                                            size: 12,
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
          ),
        ],
      ),
    );
  }
}
