import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart' as g1455;
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../auth/auth_controller.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/user_identity_widgets.dart';
import '../notifications/notification_engine.dart';
import 'home_widget_card.dart';
import 'home_widget_models.dart';
import 'home_widgets.dart';

final homeSelectedAccountProvider = StateProvider<String?>((ref) => null);
final homeWidgetReorderModeProvider = StateProvider.autoDispose<bool>(
  (ref) => false,
);

final _homePendingCountProvider = Provider.autoDispose<int>((ref) {
  return ref.watch(
    ledgerProvider.select(
      (state) => state.captureCandidates
          .where((candidate) => candidate.status == 'pending')
          .length,
    ),
  );
});

final _homeNotificationCountProvider = Provider.autoDispose<int>((ref) {
  return ref.watch(
    ledgerProvider.select((state) => unreadNotificationCount(state)),
  );
});

final _homeAuthUserProvider = Provider.autoDispose((ref) {
  return ref.watch(authControllerProvider.select((state) => state.profileUser));
});

final _homeWidgetOrderProvider =
    Provider.autoDispose<List<HomeDashboardWidgetId>>((ref) {
      final preferences = ref.watch(
        ledgerProvider.select((state) => state.preferences),
      );
      return resolveHomeWidgetOrder(
        preferences.homeWidgetOrder,
        hidden: preferences.homeWidgetHidden,
      );
    });

class HomeScreen extends ConsumerWidget {
  const HomeScreen({
    required this.onMenuPressed,
    required this.onTabSelected,
    this.discoveryDashboardKey,
    this.discoveryProfileKey,
    super.key,
  });

  final VoidCallback onMenuPressed;
  final ValueChanged<int> onTabSelected;
  final Key? discoveryDashboardKey;
  final Key? discoveryProfileKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pendingCount = ref.watch(_homePendingCountProvider);
    final notificationCount = ref.watch(_homeNotificationCountProvider);
    final widgetOrder = ref.watch(_homeWidgetOrderProvider);
    final user = ref.watch(_homeAuthUserProvider);
    final reorderMode = ref.watch(homeWidgetReorderModeProvider);

    return AppScreen(
      title: '1Wallet',
      onMenuPressed: onMenuPressed,
      actions: [
        if (reorderMode)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: g1455.GlassButtonGroup(
              finish: ref.watch(toolbarsGlassFinishProvider),
              items: [
                g1455.GlassToolbarItem(
                  icon: Icon(
                    Icons.restart_alt_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  label: 'Reset widget order',
                  onPressed: () {
                    ref.read(ledgerProvider.notifier).resetHomeWidgetOrder();
                  },
                ),
                g1455.GlassToolbarItem(
                  icon: Icon(
                    Icons.check_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  label: 'Done reordering widgets',
                  onPressed: () =>
                      ref.read(homeWidgetReorderModeProvider.notifier).state =
                          false,
                ),
              ],
            ),
          ),

        HeaderIconButton(
          icon: Icons.notifications_none_rounded,
          badge: pendingCount + notificationCount,
          onPressed: () => context.push('/notifications'),
          semanticLabel: 'Notifications',
        ),
        UnconstrainedBox(
          child: Padding(
            padding: const EdgeInsets.only(left: AppSpacing.xxs),
            child: KeyedSubtree(
              key: discoveryProfileKey,
              child: AuthUserActionButton(
                user: user,
                radius: 14,
                tooltip: 'Open profile and settings',
                onPressed: () => context.push('/settings'),
              ),
            ),
          ),
        ),
      ],
      scrollable: false,
      padding: EdgeInsets.zero,
      maxWidth: 1400,
      child: Column(
        children: [
          const _HomeSyncStatusStrip(),
          Expanded(
            child: _HomeDashboardList(
              widgetOrder: widgetOrder,
              onTabSelected: onTabSelected,
              reorderMode: reorderMode,
              onMenuPressed: onMenuPressed,
              discoveryDashboardKey: discoveryDashboardKey,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeSyncStatusStrip extends ConsumerWidget {
  const _HomeSyncStatusStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    if (auth.isLocalOnly || !auth.isAuthenticated) {
      return const SizedBox.shrink();
    }
    final sync = ref.watch(cloudSyncControllerProvider);
    if (sync.phase == CloudSyncPhase.disabled && sync.disabledReason == null) {
      return const SizedBox.shrink();
    }
    final isFailed =
        sync.phase == CloudSyncPhase.error ||
        sync.phase == CloudSyncPhase.disabled;
    if (!isFailed && !sync.pendingUpload) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final isWorking =
        sync.phase == CloudSyncPhase.checking ||
        sync.phase == CloudSyncPhase.restoring ||
        sync.phase == CloudSyncPhase.uploading;
    final lastSynced = sync.lastSyncedAt;
    final lastSyncedText = lastSynced == null
        ? 'Never synced'
        : DateFormat.MMMd().add_jm().format(lastSynced);
    final statusLabel = isWorking
        ? 'Syncing…'
        : isFailed
        ? 'Sync failed'
        : 'Changes pending';

    final statusColor = isFailed
        ? scheme.error
        : isWorking
        ? scheme.primary
        : scheme.tertiary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xxs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: AppSurfaces.panel(
          context,
          color: isFailed
              ? scheme.errorContainer.withValues(alpha: 0.28)
              : scheme.surface,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (isWorking)
                  const AppInlineSpinner(size: 14)
                else
                  Icon(
                    isFailed
                        ? Icons.cloud_off_outlined
                        : Icons.cloud_done_outlined,
                    size: 16,
                    color: statusColor,
                  ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        statusLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelLarge?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        sync.isReadOnly
                            ? 'Read-only on Web · Last synced: $lastSyncedText'
                            : 'Last synced: $lastSyncedText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                if (sync.hasConflict)
                  FilledButton.tonal(
                    onPressed: () => context.push('/sync'),
                    style: AppButtonStyles.compact(context),
                    child: const Text('Resolve'),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: isWorking
                        ? null
                        : () => ref
                              .read(cloudSyncControllerProvider.notifier)
                              .fullSync(reason: 'manual_home'),
                    style: AppButtonStyles.compact(context),
                    icon: const Icon(Icons.sync_rounded, size: 16),
                    label: Text(isWorking ? 'Syncing…' : 'Sync now'),
                  ),
              ],
            ),
            if (isFailed && (sync.error != null || sync.disabledReason != null))
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xxs),
                child: Text(
                  sync.error ?? sync.disabledReason!,
                  style: textTheme.bodySmall?.copyWith(color: scheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HomeDashboardList extends ConsumerWidget {
  const _HomeDashboardList({
    required this.widgetOrder,
    required this.onTabSelected,
    required this.reorderMode,
    required this.onMenuPressed,
    this.discoveryDashboardKey,
  });

  final List<HomeDashboardWidgetId> widgetOrder;
  final ValueChanged<int> onTabSelected;
  final bool reorderMode;
  final VoidCallback onMenuPressed;
  final Key? discoveryDashboardKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final padding = EdgeInsets.fromLTRB(
      AppSpacing.md,
      AppSpacing.xs,
      AppSpacing.md,
      AppSizes.bottomBarClearance + MediaQuery.paddingOf(context).bottom,
    );

    Widget mobileView;
    if (reorderMode) {
      mobileView = ReorderableListView.builder(
        padding: padding,
        itemCount: widgetOrder.length,
        onReorderItem: (oldIndex, newIndex) {
          _reorderHomeWidgets(ref, oldIndex, newIndex);
        },
        itemBuilder: (context, index) {
          return Padding(
            key: ValueKey('home-widget-${widgetOrder[index].storageKey}'),
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: _buildScopedHomeWidget(context, ref, state, index),
          );
        },
      );
    } else {
      mobileView = ListView.separated(
        padding: padding,
        itemCount: widgetOrder.length,
        separatorBuilder: (context, index) =>
            const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, index) =>
            _buildScopedHomeWidget(context, ref, state, index),
      );
    }
    final leftColIds = <HomeDashboardWidgetId>[];
    final midColIds = <HomeDashboardWidgetId>[];
    final rightColIds = <HomeDashboardWidgetId>[];
    for (var i = 0; i < widgetOrder.length; i++) {
      if (i % 3 == 0) {
        leftColIds.add(widgetOrder[i]);
      } else if (i % 3 == 1) {
        midColIds.add(widgetOrder[i]);
      } else {
        rightColIds.add(widgetOrder[i]);
      }
    }

    final desktopView = SingleChildScrollView(
      padding: padding,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: leftColIds.map((id) {
                    final index = widgetOrder.indexOf(id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: _buildScopedHomeWidget(context, ref, state, index),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  children: midColIds.map((id) {
                    final index = widgetOrder.indexOf(id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: _buildScopedHomeWidget(context, ref, state, index),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  children: rightColIds.map((id) {
                    final index = widgetOrder.indexOf(id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: _buildScopedHomeWidget(context, ref, state, index),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return AppResponsiveLayout(mobile: mobileView, desktop: desktopView);
  }

  Widget _buildScopedHomeWidget(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
    int index,
  ) {
    final id = widgetOrder[index];
    final accountGridIndex = widgetOrder.indexOf(
      HomeDashboardWidgetId.accountGrid,
    );
    final isAtOrAboveAccountGrid =
        (accountGridIndex != -1 && index <= accountGridIndex) ||
        id == HomeDashboardWidgetId.balanceHero ||
        id == HomeDashboardWidgetId.accountGrid;

    final canSwipeToOpenDrawer =
        !reorderMode &&
        isAtOrAboveAccountGrid &&
        id != HomeDashboardWidgetId.balanceTrend;

    final widgetCard = HomeWidgetCardReorderScope(
      reorderMode: reorderMode,
      index: index,
      label: _homeWidgetLabel(id),
      onEnterReorderMode: () => _enterReorderMode(context, ref),
      canMoveUp: index > 0,
      canMoveDown: index < widgetOrder.length - 1,
      onMoveUp: () => _moveHomeWidget(ref, index, index - 1),
      onMoveDown: () => _moveHomeWidget(ref, index, index + 1),
      child: buildHomeDashboardWidget(
        context: context,
        id: id,
        state: state,
        onTabSelected: onTabSelected,
      ),
    );

    final content = canSwipeToOpenDrawer
        ? RightSwipeToOpenDrawer(onOpenDrawer: onMenuPressed, child: widgetCard)
        : widgetCard;
    return index == 0
        ? KeyedSubtree(key: discoveryDashboardKey, child: content)
        : content;
  }

  void _enterReorderMode(BuildContext context, WidgetRef ref) {
    ref.read(homeWidgetReorderModeProvider.notifier).state = true;
  }

  void _reorderHomeWidgets(WidgetRef ref, int oldIndex, int newIndex) {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= widgetOrder.length ||
        newIndex < 0 ||
        newIndex >= widgetOrder.length) {
      return;
    }
    final next = widgetOrder.toList();
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    _saveHomeWidgetOrder(ref, next);
  }

  void _moveHomeWidget(WidgetRef ref, int oldIndex, int newIndex) {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= widgetOrder.length ||
        newIndex < 0 ||
        newIndex >= widgetOrder.length) {
      return;
    }
    final next = widgetOrder.toList();
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    _saveHomeWidgetOrder(ref, next);
  }

  void _saveHomeWidgetOrder(WidgetRef ref, List<HomeDashboardWidgetId> next) {
    ref
        .read(ledgerProvider.notifier)
        .setHomeWidgetOrder(next.map((item) => item.storageKey).toList());
  }
}

String _homeWidgetLabel(HomeDashboardWidgetId id) {
  return switch (id) {
    HomeDashboardWidgetId.balanceHero => 'Balance Hero',
    HomeDashboardWidgetId.accountGrid => 'All accounts',
    HomeDashboardWidgetId.recentRecords => 'Recent Records',
    HomeDashboardWidgetId.upcomingScheduled => 'Upcoming & due',
    HomeDashboardWidgetId.accountGroups => 'Account Groups',
    HomeDashboardWidgetId.balanceTrend => 'Balance Trend',
    HomeDashboardWidgetId.topCategories => 'Categories',
    HomeDashboardWidgetId.currencyValues => 'Currency calculator',
    HomeDashboardWidgetId.creditUtilization => 'Credit Utilization',
    HomeDashboardWidgetId.pendingReview => 'Pending Review',
    HomeDashboardWidgetId.savingsRate => 'Savings Rate',
    HomeDashboardWidgetId.tagCloud => 'Tag Breakdown',
    HomeDashboardWidgetId.safeToSpend => 'Daily Safe-to-Spend',
    HomeDashboardWidgetId.cashBurnRunway => 'Cash Runway',
    HomeDashboardWidgetId.noSpendStreak => 'No-Spend Days',
    HomeDashboardWidgetId.weekendWeekdayRatio => 'Weekend vs Weekday',
    HomeDashboardWidgetId.paydayCountdown => 'Payday',
    HomeDashboardWidgetId.nextCardBill => 'Next card bill',
    HomeDashboardWidgetId.categorySpikes => 'Unusual spending',
  };
}
