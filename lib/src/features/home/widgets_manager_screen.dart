import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/full_screen_picker.dart';
import '../common/route_scaffold.dart';
import 'home_widget_models.dart';
import 'home_widgets.dart';
import '../../widgets/date_range_popup.dart';

class WidgetsManagerScreen extends ConsumerWidget {
  const WidgetsManagerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final theme = Theme.of(context);
    final hasExtraCurrencies = hasMultipleEnabledCurrencies(
      baseCurrency: state.preferences.baseCurrency,
      enabledCurrencies: state.preferences.enabledCurrencies,
    );
    final activeOrder = resolveVisibleHomeWidgetOrder(
      persisted: state.preferences.homeWidgetOrder,
      hidden: state.preferences.homeWidgetHidden,
      baseCurrency: state.preferences.baseCurrency,
      enabledCurrencies: state.preferences.enabledCurrencies,
    );
    final visibleOrder = activeOrder.map((item) => item.storageKey).toList();

    // Present the gallery in a meaningful order: the widgets currently on Home
    // (in their Home order) first, then the remaining widgets following the
    // default order, then anything else — rather than the raw enum order.
    final gallerySeen = <HomeDashboardWidgetId>{};
    final galleryOrder = <HomeDashboardWidgetId>[];
    for (final widgetId in [
      ...activeOrder,
      ...defaultHomeWidgetOrder,
      ...HomeDashboardWidgetId.values,
    ]) {
      if (!hasExtraCurrencies &&
          widgetId == HomeDashboardWidgetId.currencyValues) {
        continue;
      }
      if (gallerySeen.add(widgetId)) galleryOrder.add(widgetId);
    }

    final headerPanel = Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final summary = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${visibleOrder.length} active on Home',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '${galleryOrder.length - visibleOrder.length} available to add',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          );
          final reset = FilledButton.tonalIcon(
            onPressed: () {
              ref.read(ledgerProvider.notifier).resetHomeWidgetOrder();
            },
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('Reset order'),
          );
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          if (constraints.maxWidth < 180 * textScale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                summary,
                const SizedBox(height: AppSpacing.sm),
                reset,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: summary),
              const SizedBox(width: AppSpacing.sm),
              reset,
            ],
          );
        },
      ),
    );

    // The settings/common agent's `RouteScaffold.scrollView` hands this
    // sliver-based body straight to `Scaffold.body` (still inside the shared
    // `SafeArea` + centered max-width wrapper), instead of eagerly measuring
    // it inside a `ListView(children: [child])`. That's what lets the
    // `SliverList.builder` below build only the previews near the viewport
    // rather than all ~16 live dashboard widgets at once.
    return RouteScaffold(
      discoveryFeature: 'home-widgets',
      title: 'Widgets Gallery',
      actions: [
        HeaderIconButton(
          icon: Icons.home_outlined,
          semanticLabel: 'Home',
          tooltip: 'Home',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/');
            }
          },
        ),
      ],
      scrollView: CustomScrollView(
        slivers: [
          // Sliver header: the active-count summary panel plus the
          // section intro text. This is a single (small, fixed) box, so
          // it's fine for it to be built eagerly.
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  headerPanel,
                  const Gap(AppSpacing.lg),
                  Text(
                    'Live Widget Previews',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Widgets are rendered live with your current data. Toggle them on or off for your Home screen.',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const Gap(AppSpacing.md),
                ],
              ),
            ),
          ),
          // Lazily-built live previews: only the ones near the viewport
          // are constructed (and their underlying dashboard data
          // recomputed), instead of all ~16 at once.
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.xxl,
            ),
            sliver: SliverList.builder(
              itemCount: galleryOrder.length,
              itemBuilder: (context, index) {
                final widgetId = galleryOrder[index];
                final isLast = index == galleryOrder.length - 1;
                return Padding(
                  padding: EdgeInsets.only(bottom: isLast ? 0 : AppSpacing.lg),
                  child: _LiveWidgetPreview(
                    widgetId: widgetId,
                    isVisible: visibleOrder.contains(widgetId.storageKey),
                    preferences: state.preferences,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveWidgetPreview extends ConsumerWidget {
  const _LiveWidgetPreview({
    required this.widgetId,
    required this.isVisible,
    required this.preferences,
  });

  final HomeDashboardWidgetId widgetId;
  final bool isVisible;
  final LedgerPreferences preferences;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(ledgerProvider);
    final datePreset =
        preferences.homeWidgetFilters[widgetId.storageKey] ??
        defaultDatePresetForHomeWidget(widgetId.storageKey);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The overlay actions
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: isVisible
                ? theme.colorScheme.primaryContainer
                : theme.colorScheme.surfaceContainerHigh,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppRadii.lg),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  isVisible
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded,
                  size: 20,
                  color: isVisible
                      ? theme.colorScheme.onPrimaryContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(
                  isVisible ? 'Added to Home' : 'Hidden',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: isVisible
                        ? theme.colorScheme.onPrimaryContainer
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                value: isVisible,
                onChanged: (value) {
                  if (value) {
                    _restoreWidget(context, ref);
                  } else {
                    _hideWidget(ref);
                  }
                },
              ),
              if (homeWidgetSupportsDateFilter(widgetId))
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.calendar_month_rounded, size: 16),
                  label: Text(homeWidgetDateLabel(datePreset)),
                  onPressed: () => _chooseDatePreset(context, ref, datePreset),
                ),
            ],
          ),
        ),
        // The actual widget preview
        Opacity(
          opacity: isVisible ? 1.0 : 0.4,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(
                color: isVisible
                    ? theme.colorScheme.primaryContainer
                    : theme.colorScheme.surfaceContainerHigh,
                width: 2,
              ),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(AppRadii.lg),
              ),
            ),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(AppRadii.lg - 2),
              ),
              child: IgnorePointer(
                child: buildHomeDashboardWidget(
                  context: context,
                  id: widgetId,
                  state: state,
                  onTabSelected: (_) {}, // no-op in preview
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _chooseDatePreset(
    BuildContext context,
    WidgetRef ref,
    String datePreset,
  ) async {
    final isCustom = datePreset.startsWith('custom:');
    final activeCustomLabel = isCustom
        ? homeWidgetDateLabel(datePreset)
        : 'Custom range';
    final presets = allowedDatePresetsForHomeWidget(widgetId.storageKey);

    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'Widget period',
      searchable: false,
      selectedValue: datePreset,
      options: [
        for (final preset in presets)
          if (preset == 'custom' || preset == 'Custom range')
            PickerOption(
              value: isCustom ? datePreset : 'custom',
              title: activeCustomLabel,
            )
          else
            PickerOption(value: preset, title: homeWidgetDateLabel(preset)),
      ],
    );
    if (next != null) {
      String resolved = next;
      if (next == 'custom' ||
          next == 'Custom range' ||
          next.startsWith('custom:')) {
        if (!context.mounted) return;
        final initial =
            parseCustomDateRange(next) ?? parseCustomDateRange(datePreset);
        final picked = await showAppDateRangePicker(
          context: context,
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
          initialDateRange: initial,
          helpText: 'Select widget date range',
        );
        if (picked == null) return;
        resolved = formatCustomDateRangeKey(picked);
      }
      if (resolved != datePreset) {
        final filters = Map<String, String>.from(preferences.homeWidgetFilters);
        filters[widgetId.storageKey] = resolved;
        await ref
            .read(ledgerProvider.notifier)
            .updatePreferencesWith(
              (livePreferences) =>
                  livePreferences.copyWith(homeWidgetFilters: filters),
            );
      }
    }
  }

  void _restoreWidget(BuildContext context, WidgetRef ref) {
    final hidden = preferences.homeWidgetHidden.toList();
    hidden.remove(widgetId.storageKey);

    final order = restoreHomeWidgetStorageKey(
      preferences.homeWidgetOrder,
      widgetId.storageKey,
    );
    ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) => livePreferences.copyWith(
            homeWidgetHidden: hidden,
            homeWidgetOrder: order,
          ),
        );
  }

  void _hideWidget(WidgetRef ref) {
    final hidden = preferences.homeWidgetHidden.toList();
    if (!hidden.contains(widgetId.storageKey)) {
      hidden.add(widgetId.storageKey);
    }
    ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) =>
              livePreferences.copyWith(homeWidgetHidden: hidden),
        );
  }
}
