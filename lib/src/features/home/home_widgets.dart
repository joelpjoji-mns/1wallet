import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:intl/intl.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'home_screen.dart';
import 'home_widgets_new.dart';
import 'home_widgets_insights.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../ledger/split_selectors.dart';
import '../../utils/currency_utils.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../transactions/transaction_row.dart';
import '../transactions/transactions_screen.dart';
import 'home_async_providers.dart';
import 'home_components.dart';
import 'home_history_link.dart';
import 'home_widget_card.dart';
import 'home_widget_models.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/date_range_popup.dart';

final _homeScheduledTransactionsProvider =
    Provider.autoDispose<List<TransactionRecord>>((ref) {
      ref.watch(ledgerProvider.select((s) => (s.transactions, s.accounts)));
      final state = ref.read(ledgerProvider);
      return scheduledTransactions(state);
    });

final _homeSortedTransactionsProvider =
    Provider.autoDispose<List<TransactionRecord>>((ref) {
      final (transactions, hideSkipped) = ref.watch(
        ledgerProvider.select(
          (s) => (s.transactions, s.preferences.hideSkippedInHistory),
        ),
      );
      final state = ref.read(ledgerProvider);
      return sortedTransactions(state, includeScheduled: false).where((t) {
        if (hideSkipped && t.status == 'void') {
          return false;
        }
        return true;
      }).toList();
    });

Widget buildHomeDashboardWidget({
  required BuildContext context,
  required HomeDashboardWidgetId id,
  required LedgerState state,
  required ValueChanged<int> onTabSelected,
}) {
  return switch (id) {
    HomeDashboardWidgetId.balanceHero => BalanceHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
    HomeDashboardWidgetId.accountGrid => AccountGridHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
    HomeDashboardWidgetId.recentRecords => RecentRecordsHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
    HomeDashboardWidgetId.balanceTrend => BalanceTrendHomeWidget(state: state),
    HomeDashboardWidgetId.currencyValues => CurrencyValuesHomeWidget(
      state: state,
    ),
    HomeDashboardWidgetId.upcomingScheduled => UpcomingDueHomeWidget(
      state: state,
    ),
    HomeDashboardWidgetId.accountGroups => AccountGroupsHomeWidget(
      state: state,
    ),
    HomeDashboardWidgetId.topCategories => TopCategoriesHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),

    HomeDashboardWidgetId.creditUtilization => CreditUtilizationWidget(
      state: state,
    ),
    HomeDashboardWidgetId.pendingReview => PendingReviewHomeWidget(
      state: state,
    ),
    HomeDashboardWidgetId.savingsRate => SavingsRateHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
    HomeDashboardWidgetId.tagCloud => TagCloudHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
    HomeDashboardWidgetId.safeToSpend => SafeToSpendHomeWidget(state: state),
    HomeDashboardWidgetId.noSpendStreak => NoSpendStreakHomeWidget(
      state: state,
    ),
    HomeDashboardWidgetId.weekendWeekdayRatio => WeekendWeekdayRatioHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
    HomeDashboardWidgetId.paydayCountdown => PaydayCountdownHomeWidget(
      state: state,
    ),
    HomeDashboardWidgetId.nextCardBill => NextCardBillHomeWidget(state: state),
    HomeDashboardWidgetId.categorySpikes => CategorySpikesHomeWidget(
      state: state,
      onTabSelected: onTabSelected,
    ),
  };
}

class BalanceHomeWidget extends ConsumerStatefulWidget {
  const BalanceHomeWidget({
    required this.state,
    required this.onTabSelected,
    super.key,
  });

  final LedgerState state;
  final ValueChanged<int> onTabSelected;

  @override
  ConsumerState<BalanceHomeWidget> createState() => _BalanceHomeWidgetState();
}

class _BalanceHomeWidgetState extends ConsumerState<BalanceHomeWidget> {
  String get _period =>
      widget.state.preferences.homeWidgetFilters['balanceHero'] ?? 'This month';

  Future<void> _onPeriodChanged(String? value) async {
    if (value == null) return;
    String resolved = value;
    if (value == 'Custom range' ||
        value == 'custom' ||
        value.startsWith('custom:')) {
      final initial =
          parseCustomDateRange(value) ?? parseCustomDateRange(_period);
      final picked = await showAppDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        initialDateRange: initial,
        helpText: 'Select balance period',
      );
      if (picked == null) return;
      resolved = formatCustomDateRangeKey(picked);
    }
    final newFilters = Map<String, String>.from(
      widget.state.preferences.homeWidgetFilters,
    );
    newFilters['balanceHero'] = resolved;
    ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) =>
              livePreferences.copyWith(homeWidgetFilters: newFilters),
        );
  }

  @override
  Widget build(BuildContext context) {
    final selectedAccountId = ref.watch(homeSelectedAccountProvider);
    final scheme = Theme.of(context).colorScheme;

    final allCurrencies = availableCurrencies(widget.state);

    String? forcedCurrency;
    if (selectedAccountId != null && selectedAccountId != 'cash_group') {
      forcedCurrency = accountById(
        widget.state,
        selectedAccountId,
      )?.currency.toUpperCase();
    }

    var displayCurrency =
        forcedCurrency ??
        widget.state.preferences.displayCurrency.toUpperCase();
    if (forcedCurrency == null &&
        !allCurrencies.contains(displayCurrency) &&
        allCurrencies.isNotEmpty) {
      displayCurrency = allCurrencies.first;
    }

    final total = ref.watch(
      homeTotalBalanceProvider((
        accountId: selectedAccountId,
        targetCurrency: displayCurrency,
      )),
    );

    final flow = ref.watch(
      homeFlowForPeriodProvider((
        period: _period,
        accountId: selectedAccountId,
        targetCurrency: displayCurrency,
      )),
    );

    final currencyBreakdown = ref.watch(
      homeCurrencyBreakdownProvider(selectedAccountId),
    );
    final unconverted = ref.watch(
      homeUnconvertedBalancesProvider((
        accountId: selectedAccountId,
        targetCurrency: displayCurrency,
      )),
    );

    final reorderScope = HomeWidgetCardReorderScope.maybeOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.sm * 0.75,
      ),
      decoration: AppSurfaces.panel(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HomeWidgetReorderableIcon(
                    icon: Icons.account_balance_wallet_outlined,
                    iconColor: scheme.primary,
                    size: 32,
                    iconSize: 18,
                    borderRadius: AppRadii.sm,
                    onTap: () => _openHistory(),
                    tooltip: 'View records',
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    'Balance',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: AppSpacing.xs),
              // Period and currency always share the title line; they scale
              // down on narrow phones instead of wrapping below it.
              if (reorderScope?.reorderMode ?? false)
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlassIconButton(
                          semanticLabel: 'Move up ${reorderScope!.label}',
                          icon: const Icon(Icons.keyboard_arrow_up_rounded),
                          onPressed: reorderScope.canMoveUp
                              ? reorderScope.onMoveUp
                              : null,
                          quality: GlassQuality.minimal,
                        ),
                        GlassIconButton(
                          semanticLabel: 'Move down ${reorderScope.label}',
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                          onPressed: reorderScope.canMoveDown
                              ? reorderScope.onMoveDown
                              : null,
                          quality: GlassQuality.minimal,
                        ),
                      ],
                    ),
                  ),
                )
              else
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        () {
                          final isCustom = _period.startsWith('custom:');
                          final activeCustomLabel = isCustom
                              ? homeWidgetDateLabel(_period)
                              : 'Custom range';
                          final options = [
                            for (final opt in standardHomeDateFilterOptions)
                              if (opt == 'Custom range' || opt == 'custom')
                                GlassDropdownOption(
                                  isCustom ? _period : 'custom',
                                  activeCustomLabel,
                                  icon: Icons.date_range_rounded,
                                )
                              else
                                GlassDropdownOption(
                                  opt,
                                  homeWidgetDateLabel(opt),
                                ),
                            if (isCustom &&
                                !standardHomeDateFilterOptions.contains(
                                  'Custom range',
                                ) &&
                                !standardHomeDateFilterOptions.contains(
                                  'custom',
                                ))
                              GlassDropdownOption(
                                _period,
                                activeCustomLabel,
                                icon: Icons.date_range_rounded,
                              ),
                          ];
                          final matchedOption = standardHomeDateFilterOptions
                              .cast<String?>()
                              .firstWhere((opt) {
                                if (opt == null) return false;
                                if (opt == _period) return true;
                                final o = opt.toLowerCase().replaceAll(
                                  RegExp(r'[\s_]'),
                                  '',
                                );
                                final f = _period.toLowerCase().replaceAll(
                                  RegExp(r'[\s_]'),
                                  '',
                                );
                                return o == f;
                              }, orElse: () => null);
                          final resolvedValue = isCustom
                              ? _period
                              : (matchedOption ??
                                    (standardHomeDateFilterOptions.contains(
                                          _period,
                                        )
                                        ? _period
                                        : 'This month'));
                          return GlassDropdownPill<String>(
                            scale: kHomeCornerControlScale,
                            value: resolvedValue,
                            options: options,
                            onChanged: _onPeriodChanged,
                            onPrevious: () {
                              final shifted =
                                  (resolvedValue == 'All time' ||
                                      resolvedValue == 'all' ||
                                      resolvedValue == 'allTime')
                                  ? shiftDateFilter('This month', -1)
                                  : shiftDateFilter(resolvedValue, -1);
                              _onPeriodChanged(shifted);
                            },
                            onNext: () {
                              final shifted =
                                  (resolvedValue == 'All time' ||
                                      resolvedValue == 'all' ||
                                      resolvedValue == 'allTime')
                                  ? 'This month'
                                  : shiftDateFilter(resolvedValue, 1);
                              _onPeriodChanged(shifted);
                            },
                            icon: Icons.calendar_month_rounded,
                            semanticLabel: 'Balance period',
                          );
                        }(),
                        const SizedBox(
                          width: AppSpacing.xs * kHomeCornerControlScale,
                        ),
                        if (allCurrencies.length > 1 && forcedCurrency == null)
                          GlassDropdownPill<String>(
                            scale: kHomeCornerControlScale,
                            value: displayCurrency,
                            options: [
                              for (final currency in allCurrencies)
                                GlassDropdownOption(currency, currency),
                            ],
                            onChanged: (val) {
                              ref
                                  .read(ledgerProvider.notifier)
                                  .setDisplayCurrency(val);
                            },
                            icon: Icons.currency_exchange_rounded,
                            semanticLabel: 'Display currency',
                            maxLabelWidth: 50,
                          )
                        else
                          HomeBalancePill(
                            label: displayCurrency,
                            icon: Icons.currency_exchange_rounded,
                            onTap: forcedCurrency == null
                                ? () => context.push('/currencies')
                                : null,
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxxs * 0.75),
          TweenAnimationBuilder<double>(
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutCubic,
            tween: Tween<double>(
              begin: total.amountMinor.toDouble(),
              end: total.amountMinor.toDouble(),
            ),
            builder: (context, amountMinor, child) {
              return FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: PrivacyText(
                  formatMoney(
                    total.copyWith(amountMinor: amountMinor.round()),
                    widget.state.preferences.locale,
                  ),
                  maxLines: 1,
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.2,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: AppSpacing.xs * 0.75),
          if (currencyBreakdown.isNotEmpty) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final money in currencyBreakdown) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: AppSpacing.xxxs,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: PrivacyText(
                        '${money.currency} ${formatMoney(money, widget.state.preferences.locale)}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (money != currencyBreakdown.last)
                      const SizedBox(width: AppSpacing.xs),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xs * 0.75),
          ],
          if (unconverted.isNotEmpty) ...[
            HomeUnconvertedBalanceWarning(
              balances: unconverted,
              targetCurrency: displayCurrency,
              locale: widget.state.preferences.locale,
            ),
            const SizedBox(height: AppSpacing.xs * 0.75),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final income = InkWell(
                onTap: () => _openHistory(type: 'income'),
                borderRadius: BorderRadius.circular(AppRadii.md),
                child: HomeFlowPanel(
                  label: 'Income',
                  value: flow.income,
                  locale: widget.state.preferences.locale,
                  tone: MetricTone.positive,
                ),
              );
              final expense = InkWell(
                onTap: () => _openHistory(type: 'expense'),
                borderRadius: BorderRadius.circular(AppRadii.md),
                child: HomeFlowPanel(
                  label: 'Expense',
                  value: flow.expense,
                  locale: widget.state.preferences.locale,
                  tone: MetricTone.danger,
                ),
              );
              final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
              if (constraints.maxWidth < 220 * textScale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    income,
                    const SizedBox(height: AppSpacing.sm * 0.75),
                    expense,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: income),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: expense),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// Balance and flow follow the selected account, so History keeps it.
  void _openHistory({String type = 'all'}) => openHistoryFromWidget(
    ref,
    widget.onTabSelected,
    period: _period,
    type: type,
    keepAccount: true,
  );
}

class AccountGridHomeWidget extends ConsumerWidget {
  const AccountGridHomeWidget({
    required this.state,
    required this.onTabSelected,
    super.key,
  });

  final LedgerState state;
  final ValueChanged<int> onTabSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedAccountId = ref.watch(homeSelectedAccountProvider);
    final balances = ref.watch(homeAccountBalanceMapProvider);
    final accounts =
        state.accounts
            .where((account) => !account.isArchived && account.showOnHome)
            .toList()
          ..sort((left, right) => left.sortOrder.compareTo(right.sortOrder));

    return HomeWidgetCard(
      title: 'All accounts',
      subtitle: selectedAccountId != null
          ? 'Tap selected account again to show all'
          : 'Select an account to filter',
      icon: Icons.grid_view_rounded,
      iconColor: Theme.of(context).colorScheme.primary,
      actionLabel: 'Manage',
      onAction: () {
        if (selectedAccountId != null) {
          final account = accountById(state, selectedAccountId);
          if (account != null &&
              (account.type == 'loan' || account.type == 'overdraft')) {
            context.push('/loans/$selectedAccountId');
          } else {
            context.push('/account/$selectedAccountId');
          }
        } else {
          onTabSelected(3);
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width - AppSpacing.md * 2;
          const spacing = AppSpacing.xs;
          final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
          final columns =
              ((availableWidth + spacing) / (96 * textScale + spacing))
                  .floor()
                  .clamp(1, 3);
          final tileWidth =
              (availableWidth - spacing * (columns - 1)) / columns;
          // Reserve the secondary balance line on every tile when any tile
          // needs it so the grid keeps a uniform tile height.
          final reserveSecondaryLine = accounts.any(
            (account) =>
                _accountTileLabels(state, account, balances).secondary != null,
          );
          Widget tile(Account account) => SizedBox(
            width: tileWidth.clamp(0, availableWidth),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity:
                  selectedAccountId == null || selectedAccountId == account.id
                  ? 1.0
                  : 0.35,
              child: _AccountTile(
                state: state,
                account: account,
                balances: balances,
                reserveSecondaryLine: reserveSecondaryLine,
              ),
            ),
          );
          // Rows stretch every tile to the tallest one so badges or scaled
          // amounts never make neighbouring tiles visibly uneven.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < accounts.length; i += columns) ...[
                if (i > 0) const SizedBox(height: spacing),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (
                        var j = i;
                        j < math.min(i + columns, accounts.length);
                        j++
                      ) ...[
                        if (j > i) const SizedBox(width: spacing),
                        tile(accounts[j]),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class RecentRecordsHomeWidget extends ConsumerWidget {
  const RecentRecordsHomeWidget({
    required this.state,
    required this.onTabSelected,
    super.key,
  });

  final LedgerState state;
  final ValueChanged<int> onTabSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedAccountId = ref.watch(homeSelectedAccountProvider);
    final selectedAccount = selectedAccountId != null
        ? accountById(state, selectedAccountId)
        : null;
    final period = getHomeWidgetFilterForWidget(
      state.preferences.homeWidgetFilters,
      'recentRecords',
    );
    final range = homeWidgetDateRange(period);
    final recent = ref
        .watch(_homeSortedTransactionsProvider)
        .where(
          (t) =>
              (selectedAccountId == null ||
                  t.accountId == selectedAccountId ||
                  t.counterAccountId == selectedAccountId) &&
              !t.occurredAt.isBefore(range.start) &&
              t.occurredAt.isBefore(range.end),
        )
        .take(25)
        .toList();

    return HomeWidgetCard(
      title: 'Recent records',
      subtitle: selectedAccount != null
          ? 'Filtered by ${selectedAccount.name}'
          : null,
      icon: Icons.format_list_bulleted_rounded,
      iconColor: Theme.of(context).colorScheme.primary,
      actionLabel: 'View',
      onAction: () => openHistoryFromWidget(
        ref,
        onTabSelected,
        period: period,
        keepAccount: true,
      ),
      dateFilter: period,
      dateFilterOptions: recentRecordsDateFilterOptions,
      onDateFilterChanged: (value) {
        final newFilters = Map<String, String>.from(
          state.preferences.homeWidgetFilters,
        );
        newFilters['recentRecords'] = value;
        ref
            .read(ledgerProvider.notifier)
            .updatePreferencesWith(
              (livePreferences) =>
                  livePreferences.copyWith(homeWidgetFilters: newFilters),
            );
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 275),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) {
            return Stack(
              alignment: Alignment.topCenter,
              children: <Widget>[...previousChildren, ?currentChild],
            );
          },
          transitionBuilder: (child, animation) {
            final inAnimation =
                Tween<Offset>(
                  begin: const Offset(0.0, 0.12),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                );
            final outAnimation =
                Tween<Offset>(
                  begin: const Offset(0.0, -0.15),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(parent: animation, curve: Curves.easeInCubic),
                );
            final isIncoming =
                child.key ==
                (recent.isEmpty
                    ? ValueKey(
                        'recent_empty_${selectedAccountId ?? "all"}_$period',
                      )
                    : ValueKey(
                        'recent_list_${selectedAccountId ?? "all"}_${recent.map((t) => t.id).take(10).join("_")}',
                      ));

            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: isIncoming ? inAnimation : outAnimation,
                child: child,
              ),
            );
          },
          child: recent.isEmpty
              ? KeyedSubtree(
                  key: ValueKey(
                    'recent_empty_${selectedAccountId ?? "all"}_$period',
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 275),
                    child: Center(
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: EmptyState(
                          icon: Icons.receipt_long_outlined,
                          title: selectedAccount != null
                              ? 'No records for ${selectedAccount.name}'
                              : 'No records for $period',
                          body: selectedAccount != null
                              ? 'Tap the account tile above to clear the filter.'
                              : 'Your latest transactions in this period will appear here.',
                        ),
                      ),
                    ),
                  ),
                )
              : KeyedSubtree(
                  key: ValueKey(
                    'recent_list_${selectedAccountId ?? "all"}_${recent.map((t) => t.id).take(10).join("_")}',
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: 275,
                      maxHeight: 275,
                    ),
                    child: Scrollbar(
                      thumbVisibility: false,
                      child: ListView.separated(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.zero,
                        itemCount: recent.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: AppSpacing.xxs),
                        itemBuilder: (context, index) {
                          final transaction = recent[index];
                          return TransactionRow(
                            key: ValueKey(transaction.id),
                            state: state,
                            transaction: transaction,
                            glass: false,
                            onTap: () =>
                                context.push('/transaction/${transaction.id}'),
                          );
                        },
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class BalanceTrendHomeWidget extends ConsumerStatefulWidget {
  const BalanceTrendHomeWidget({required this.state, super.key});

  final LedgerState state;

  @override
  ConsumerState<BalanceTrendHomeWidget> createState() =>
      _BalanceTrendHomeWidgetState();
}

class _BalanceTrendHomeWidgetState
    extends ConsumerState<BalanceTrendHomeWidget> {
  String _period = 'This month';
  static const double _chartHeight = 200.0;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final filterSaved =
        widget.state.preferences.homeWidgetFilters['balanceTrend'];
    if (filterSaved != null && filterSaved.isNotEmpty) {
      if (mounted) setState(() => _period = filterSaved);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('balance_trend_period');
    if (saved != null && mounted) {
      setState(() {
        _period = saved;
      });
    }
  }

  Future<void> _savePreference(String value) async {
    final newFilters = Map<String, String>.from(
      widget.state.preferences.homeWidgetFilters,
    );
    newFilters['balanceTrend'] = value;
    await ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) =>
              livePreferences.copyWith(homeWidgetFilters: newFilters),
        );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('balance_trend_period', value);
  }

  /// Scroll offset in days relative to "now".
  /// 0 means "now" sits at the right edge of the viewport.
  /// Positive => scrolled into the future (chart shows later dates).
  /// Negative => scrolled further into the past.
  double _scrollOffset = 0.0;
  double? _touchedIndex;

  int get _zoomDays {
    if (_period.startsWith('custom:') || _period.startsWith('Custom:')) {
      final range = parseCustomDateRange(_period);
      if (range != null) {
        final days = range.end.difference(range.start).inDays;
        return days > 0 ? days : 1;
      }
    }
    switch (_period) {
      case 'This week':
        return 7;
      case 'This month':
      case 'Last month':
      case '30 days':
        return 30;
      case '6 months':
        return 180;
      case '1 year':
      case 'This year':
        return 365;
      case 'All time':
        return 365 * 3;
      default:
        return 30;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedAccountId = ref.watch(homeSelectedAccountProvider);
    final selectedAccount = selectedAccountId != null
        ? accountById(widget.state, selectedAccountId)
        : null;

    final allCurrencies = availableCurrencies(widget.state);
    String? forcedCurrency;
    if (selectedAccountId != null && selectedAccountId != 'cash_group') {
      forcedCurrency = selectedAccount?.currency.toUpperCase();
    }

    var displayCurrency =
        forcedCurrency ??
        widget.state.preferences.displayCurrency.toUpperCase();
    if (forcedCurrency == null &&
        !allCurrencies.contains(displayCurrency) &&
        allCurrencies.isNotEmpty) {
      displayCurrency = allCurrencies.first;
    }

    final accountFilterName = selectedAccountId != null
        ? (selectedAccountId == 'cash_group'
              ? 'Cash'
              : (selectedAccount?.name ?? 'Selected account'))
        : null;
    final periodLabel = homeWidgetDateLabel(_period);
    final fallbackSubtitle = accountFilterName != null
        ? '$accountFilterName · $periodLabel'
        : periodLabel;

    final now = DateTime.now();
    final nowRounded = DateTime(now.year, now.month, now.day);

    // Always load ALL past data and 2 years of future projections.
    final futureEnd = nowRounded.add(const Duration(days: 365 * 2));

    final pastTrendAsync = ref.watch(
      homeBalanceTrendProvider((
        start: null,
        end: nowRounded,
        accountId: selectedAccountId,
        targetCurrency: displayCurrency,
      )),
    );
    final futureTrendAsync = ref.watch(
      homeBalanceFutureTrendProvider((
        start: nowRounded,
        end: futureEnd,
        accountId: selectedAccountId,
        targetCurrency: displayCurrency,
      )),
    );

    final scheme = Theme.of(context).colorScheme;

    if (pastTrendAsync.isLoading || futureTrendAsync.isLoading) {
      return RepaintBoundary(
        child: HomeWidgetCard(
          title: 'Balance trend',
          subtitle: fallbackSubtitle,
          icon: Icons.bar_chart_rounded,
          iconColor: scheme.primary,
          headerTrailing: _buildDropdown(),
          child: const SizedBox(
            height: _chartHeight,
            child: Center(child: Text('Preparing balance trend...')),
          ),
        ),
      );
    }

    // Surface a genuine computation failure distinctly from "no data yet" so
    // it isn't silently swallowed into an empty-state message.
    final pastFailed = pastTrendAsync.hasError && !pastTrendAsync.hasValue;
    final futureFailed =
        futureTrendAsync.hasError && !futureTrendAsync.hasValue;
    if (pastFailed || futureFailed) {
      return RepaintBoundary(
        child: HomeWidgetCard(
          title: 'Balance trend',
          subtitle: fallbackSubtitle,
          icon: Icons.bar_chart_rounded,
          iconColor: scheme.primary,
          headerTrailing: _buildDropdown(),
          child: const SizedBox(
            height: _chartHeight,
            child: EmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Could not load balance trend',
              body: 'Please try again later.',
              tone: MetricTone.danger,
            ),
          ),
        ),
      );
    }

    final pastTrend = pastTrendAsync.value ?? const [];
    final futureTrend = futureTrendAsync.value ?? const [];

    if (pastTrend.isEmpty && futureTrend.isEmpty) {
      return HomeWidgetCard(
        title: 'Balance trend',
        subtitle: fallbackSubtitle,
        icon: Icons.bar_chart_rounded,
        iconColor: scheme.primary,
        headerTrailing: _buildDropdown(),
        child: const SizedBox(
          height: _chartHeight,
          child: EmptyState(
            icon: Icons.bar_chart_rounded,
            title: 'No data for this period',
            body: 'Try another period.',
          ),
        ),
      );
    }

    // Merge past + future into one indexed value list.
    // Index 0 = earliest past day, index pastN-1 = "now",
    // index pastN = first future day, etc.
    final pastValues = pastTrend.map((p) => p.balance.amountMinor).toList();
    final futureValues = futureTrend.map((p) => p.balance.amountMinor).toList();

    final pastN = pastValues.length;
    final futureN = futureValues.length;
    // Combined timeline (future index 0 == past last point, so skip it)
    final allValues = [
      ...pastValues,
      if (futureN > 1) ...futureValues.sublist(1),
    ];
    final totalN = allValues.length;

    // "now" sits at index pastN - 1 in allValues
    final nowIndex = pastN > 0 ? pastN - 1 : 0;

    // Determine zoom window size
    int zoomDays = _zoomDays;
    if (zoomDays == 0) {
      // "All time"
      zoomDays = math.max(1, totalN);
    }

    // Clamp scroll offset so the viewport can't go beyond data bounds.
    // viewRight = nowIndex + _scrollOffset  (right edge of viewport in index space)
    // viewLeft  = viewRight - zoomDays
    final maxScrollOffset = (totalN - 1 - nowIndex)
        .toDouble(); // right edge at last point
    final minScrollOffset = -(nowIndex - zoomDays)
        .toDouble(); // left edge at first point
    _scrollOffset = _scrollOffset.clamp(
      math.min(minScrollOffset, maxScrollOffset),
      maxScrollOffset,
    );

    final viewRight = (nowIndex + _scrollOffset).clamp(
      0.0,
      (totalN - 1).toDouble(),
    );
    final viewLeft = (viewRight - zoomDays).clamp(0.0, (totalN - 1).toDouble());

    // Extract the visible window (with a small buffer for smooth edges)
    final iStart = math.max(0, viewLeft.floor() - 2);
    final iEnd = math.min(totalN - 1, viewRight.ceil() + 2);

    // Visible values for Y-axis scaling
    final visibleValues = allValues.sublist(iStart, iEnd + 1);
    if (visibleValues.isEmpty) {
      return HomeWidgetCard(
        title: 'Balance trend',
        subtitle: fallbackSubtitle,
        icon: Icons.bar_chart_rounded,
        iconColor: scheme.primary,
        headerTrailing: _buildDropdown(),
        child: const SizedBox(
          height: _chartHeight,
          child: EmptyState(
            icon: Icons.bar_chart_rounded,
            title: 'No data for this period',
            body: 'Try another period.',
          ),
        ),
      );
    }

    var minY = visibleValues.reduce(math.min).toDouble();
    var maxY = visibleValues.reduce(math.max).toDouble();
    if (maxY == minY) {
      final pad = math.max(100000.0, maxY.abs() * 0.1);
      maxY += pad;
      minY -= pad;
    }

    // Nice Y interval
    final rawSpan = maxY - minY;
    double niceInterval = 1.0;
    if (rawSpan > 0) {
      final roughStep = rawSpan / 4;
      final magnitude = math
          .pow(
            10,
            (math.log(roughStep > 0 ? roughStep : 1) / math.ln10).floor(),
          )
          .toDouble();
      final normalizedStep = roughStep / magnitude;
      double niceStep;
      if (normalizedStep < 1.5) {
        niceStep = 1.0;
      } else if (normalizedStep < 3.5) {
        niceStep = 2.0;
      } else if (normalizedStep < 7.5) {
        niceStep = 5.0;
      } else {
        niceStep = 10.0;
      }
      niceInterval = niceStep * magnitude;
      if (rawSpan >= 100000 && niceInterval < 100000) {
        niceInterval = 100000.0;
      } else if (rawSpan >= 1000 && niceInterval < 1000) {
        niceInterval = 1000.0;
      }
    }

    minY = (minY / niceInterval).floor() * niceInterval;
    maxY = (maxY / niceInterval).ceil() * niceInterval;
    if (minY == maxY) {
      minY -= niceInterval;
      maxY += niceInterval;
    }

    String formatCompact(num amountMinor) {
      if (amountMinor == 0) return '0';
      final divisor = math.pow(
        10,
        minorUnitsForCurrency(widget.state.preferences.displayCurrency),
      );
      final absVal = (amountMinor / divisor).abs();
      final majorInterval = niceInterval / divisor;
      final sign = amountMinor < 0 ? '-' : '';
      String trimUnit(double scaled, double unitStep) {
        final decimals = unitStep >= 1 ? 0 : (unitStep >= 0.1 ? 1 : 2);
        if (decimals == 0 || (scaled - scaled.roundToDouble()).abs() < 0.005) {
          return scaled.round().toString();
        }
        return scaled
            .toStringAsFixed(decimals)
            .replaceFirst(RegExp(r'\.?0+$'), '');
      }

      if (majorInterval >= 10000 || absVal >= 100000) {
        if (absVal >= 100000) {
          return '$sign${trimUnit(absVal / 100000, majorInterval / 100000)}L';
        }
        if (absVal >= 1000) {
          return '$sign${trimUnit(absVal / 1000, majorInterval / 1000)}K';
        }
      } else if (majorInterval >= 100 || absVal >= 1000) {
        if (absVal >= 1000) {
          return '$sign${trimUnit(absVal / 1000, majorInterval / 1000)}K';
        }
      }
      return '$sign${absVal.round()}';
    }

    // Build spots for past and future portions within visible range.
    // Use the global index as the X coordinate.
    final step = (iEnd - iStart) > 300 ? ((iEnd - iStart) / 300).ceil() : 1;

    final pastSpots = <FlSpot>[];
    final futureSpots = <FlSpot>[];

    for (int i = iStart; i <= iEnd; i += step) {
      final spot = FlSpot(i.toDouble(), allValues[i].toDouble());
      if (i < nowIndex) {
        pastSpots.add(spot);
      } else if (i == nowIndex) {
        // Shared "now" point belongs to both lines
        pastSpots.add(spot);
        futureSpots.add(spot);
      } else {
        futureSpots.add(spot);
      }
    }
    // Ensure the boundary points are included
    if (pastSpots.isNotEmpty &&
        pastSpots.last.x < nowIndex &&
        nowIndex >= iStart &&
        nowIndex <= iEnd) {
      pastSpots.add(
        FlSpot(nowIndex.toDouble(), allValues[nowIndex].toDouble()),
      );
    }
    if (futureSpots.isEmpty && nowIndex >= iStart && nowIndex <= iEnd) {
      futureSpots.add(
        FlSpot(nowIndex.toDouble(), allValues[nowIndex].toDouble()),
      );
    }
    // Ensure last visible point is included
    if (iEnd > nowIndex && (iEnd % step != 0 || iEnd != iStart)) {
      final lastFutureSpot = FlSpot(
        iEnd.toDouble(),
        allValues[iEnd].toDouble(),
      );
      if (futureSpots.isEmpty || futureSpots.last.x < iEnd) {
        futureSpots.add(lastFutureSpot);
      }
    }
    if (iEnd < nowIndex && (iEnd % step != 0 || iEnd != iStart)) {
      final lastPastSpot = FlSpot(iEnd.toDouble(), allValues[iEnd].toDouble());
      if (pastSpots.isEmpty || pastSpots.last.x < iEnd) {
        pastSpots.add(lastPastSpot);
      }
    }

    final double nowX = nowIndex.toDouble();

    int computeXIntervalDays(int zoom) {
      if (zoom <= 7) return 2;
      if (zoom <= 14) return 4;
      if (zoom <= 21) return 7;
      if (zoom <= 35) return 10;
      if (zoom <= 60) return 15;
      if (zoom <= 100) return 25;
      if (zoom <= 180) return 45;
      if (zoom <= 365) return 90;
      return math.max(1, (zoom / 4).round());
    }

    final intervalDays = computeXIntervalDays(zoomDays);

    // Date label for the subtitle
    final leftDate = pastTrend.isNotEmpty
        ? pastTrend.first.date.add(Duration(days: viewLeft.round()))
        : nowRounded;
    final rightDate = pastTrend.isNotEmpty
        ? pastTrend.first.date.add(Duration(days: viewRight.round()))
        : nowRounded;
    final trendRangeLabel =
        '${_shortDate(leftDate, widget.state.preferences.locale)} · ${_shortDate(rightDate, widget.state.preferences.locale)}';
    final subtitle = accountFilterName != null
        ? '$accountFilterName · $trendRangeLabel'
        : trendRangeLabel;
    String spokenBalance(Money balance) => spokenMoneyIfPrivate(
      widget.state,
      formatMoney(balance, widget.state.preferences.locale),
    );
    final chartSummary = pastTrend.isEmpty
        ? 'Balance trend, no data yet'
        : 'Balance trend, $trendRangeLabel, from '
              '${spokenBalance(pastTrend.first.balance)}, latest '
              '${spokenBalance(pastTrend.last.balance)}';

    return Semantics(
      container: true,
      label: chartSummary,
      child: RepaintBoundary(
        child: HomeWidgetCard(
          title: 'Balance trend',
          subtitle: subtitle,
          icon: Icons.bar_chart_rounded,
          iconColor: scheme.primary,
          headerTrailing: _buildDropdown(),
          child: GestureDetector(
            onHorizontalDragUpdate: (details) {
              setState(() {
                _touchedIndex = null;
                // Convert pixel drag to index-space movement.
                // Dragging right => scroll into the past (decrease offset).
                final pixelsPerDay =
                    (MediaQuery.of(context).size.width - 64) / zoomDays;
                _scrollOffset -= details.delta.dx / pixelsPerDay;
              });
            },
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(
                    right: AppSpacing.md,
                    top: AppSpacing.md,
                  ),
                  child: SizedBox(
                    height: _chartHeight,
                    child: RepaintBoundary(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final chartWidth = constraints.maxWidth - 52.0;
                          final isTouchedVisible =
                              _touchedIndex != null &&
                              _touchedIndex! >= viewLeft &&
                              _touchedIndex! <= viewRight &&
                              chartWidth > 0;
                          Widget? touchedDateBadge;
                          if (isTouchedVisible) {
                            final touchedIdx = _touchedIndex!.round().clamp(
                              0,
                              totalN - 1,
                            );
                            final touchedDate = pastTrend.isNotEmpty
                                ? pastTrend.first.date.add(
                                    Duration(days: touchedIdx),
                                  )
                                : nowRounded.add(
                                    Duration(days: touchedIdx - nowIndex),
                                  );
                            final isNow = touchedIdx == nowIndex;
                            final dateText = isNow
                                ? 'Now · ${_shortDate(touchedDate, widget.state.preferences.locale)}'
                                : _shortDate(
                                    touchedDate,
                                    widget.state.preferences.locale,
                                  );
                            final rawCenterX =
                                52.0 +
                                ((_touchedIndex! - viewLeft) /
                                        (viewRight - viewLeft)) *
                                    chartWidth;
                            final clampedCenterX = rawCenterX.clamp(
                              52.0 + 20.0,
                              constraints.maxWidth - 20.0,
                            );

                            touchedDateBadge = Positioned(
                              left: clampedCenterX,
                              bottom: AppSpacing.xxxs,
                              child: FractionalTranslation(
                                translation: const Offset(-0.5, 0),
                                child: IgnorePointer(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppSpacing.xs,
                                      vertical: AppSpacing.xxxs,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.primary,
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.xs,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: scheme.shadow.withAlphaFactor(
                                            0.2,
                                          ),
                                          blurRadius: 4,
                                          offset: const Offset(0, 1),
                                        ),
                                      ],
                                    ),
                                    child: Text(
                                      dateText,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: scheme.onPrimary,
                                            fontWeight: FontWeight.bold,
                                          ),
                                      softWrap: false,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }

                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              LineChart(
                                LineChartData(
                                  clipData: const FlClipData.all(),
                                  gridData: FlGridData(
                                    horizontalInterval: niceInterval,
                                    verticalInterval: 1.0,
                                    getDrawingHorizontalLine: (value) => FlLine(
                                      color: scheme.outlineVariant
                                          .withAlphaFactor(0.25),
                                      strokeWidth: 0.5,
                                      dashArray: [3, 5],
                                    ),
                                    getDrawingVerticalLine: (value) {
                                      final idx = value.round();
                                      if ((value - idx).abs() < 0.05 &&
                                          ((idx - nowIndex).abs() %
                                                  intervalDays) ==
                                              0) {
                                        return FlLine(
                                          color: scheme.outlineVariant
                                              .withAlphaFactor(0.25),
                                          strokeWidth: 0.5,
                                          dashArray: [3, 5],
                                        );
                                      }
                                      return const FlLine(
                                        color: Colors.transparent,
                                        strokeWidth: 0,
                                      );
                                    },
                                  ),
                                  titlesData: FlTitlesData(
                                    topTitles: const AxisTitles(),
                                    rightTitles: const AxisTitles(),
                                    leftTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        reservedSize: 56,
                                        interval: niceInterval,
                                        getTitlesWidget: (value, meta) {
                                          return PrivacyText(
                                            formatCompact(value),
                                            maxLines: 1,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                          );
                                        },
                                      ),
                                    ),
                                    bottomTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        reservedSize: 32,
                                        interval: 1.0,
                                        getTitlesWidget: (value, meta) {
                                          final idx = value.round();
                                          if ((value - idx).abs() > 0.05 ||
                                              idx < 0 ||
                                              idx >= totalN) {
                                            return const SizedBox.shrink();
                                          }

                                          final plotWidth = meta.parentAxisSize;
                                          final visibleSpan = math.max(
                                            1.0,
                                            meta.max - meta.min,
                                          );
                                          final maxLabels = (plotWidth / 82)
                                              .floor()
                                              .clamp(2, 8);
                                          final minSpacingDays =
                                              (visibleSpan / (maxLabels - 1))
                                                  .ceil();
                                          final effectiveInterval =
                                              maxLabels >= 6
                                              ? math.max(1, minSpacingDays)
                                              : math.max(
                                                  intervalDays,
                                                  minSpacingDays,
                                                );

                                          // Only show dates aligned with nowIndex using an interval
                                          // wide enough for the actual plot width.
                                          final distFromNow = (idx - nowIndex)
                                              .abs();
                                          if (maxLabels <= 2) {
                                            final firstIdx = meta.min.ceil();
                                            final lastIdx = meta.max.floor();
                                            if (idx != firstIdx &&
                                                idx != lastIdx) {
                                              return const SizedBox.shrink();
                                            }
                                          } else if (distFromNow %
                                                  effectiveInterval !=
                                              0) {
                                            return const SizedBox.shrink();
                                          } else if (idx != nowIndex) {
                                            final nowPixel =
                                                ((nowIndex - meta.min) /
                                                    visibleSpan) *
                                                plotWidth;
                                            if ((meta.axisPosition - nowPixel)
                                                    .abs() <
                                                74.0) {
                                              return const SizedBox.shrink();
                                            }
                                          }

                                          // Hide this static date if it would collide with the touched date badge.
                                          if (_touchedIndex != null &&
                                              _touchedIndex! >= meta.min &&
                                              _touchedIndex! <= meta.max) {
                                            final touchedPixel =
                                                ((_touchedIndex! - meta.min) /
                                                    (meta.max - meta.min)) *
                                                meta.parentAxisSize;
                                            if ((meta.axisPosition -
                                                        touchedPixel)
                                                    .abs() <
                                                34.0) {
                                              return const SizedBox.shrink();
                                            }
                                          }

                                          final date = pastTrend.isNotEmpty
                                              ? pastTrend.first.date.add(
                                                  Duration(days: idx),
                                                )
                                              : nowRounded.add(
                                                  Duration(
                                                    days: idx - nowIndex,
                                                  ),
                                                );

                                          final isCurrentDate = idx == nowIndex;
                                          final dateText = _shortDate(
                                            date,
                                            widget.state.preferences.locale,
                                          );

                                          return SideTitleWidget(
                                            meta: meta,
                                            fitInside:
                                                SideTitleFitInsideData.fromTitleMeta(
                                                  meta,
                                                  distanceFromEdge: 4,
                                                ),
                                            child: Text(
                                              dateText,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall
                                                  ?.copyWith(
                                                    color: isCurrentDate
                                                        ? scheme.primary
                                                        : scheme
                                                              .onSurfaceVariant,
                                                    fontWeight: isCurrentDate
                                                        ? FontWeight.w800
                                                        : FontWeight.w600,
                                                  ),
                                              softWrap: false,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                  borderData: FlBorderData(show: false),
                                  minX: viewLeft,
                                  maxX: viewRight,
                                  minY: minY,
                                  maxY: maxY,
                                  extraLinesData: ExtraLinesData(
                                    horizontalLines: [
                                      HorizontalLine(
                                        y: 0,
                                        color: scheme.onSurfaceVariant
                                            .withAlphaFactor(0.3),
                                        strokeWidth: 1,
                                      ),
                                    ],
                                    verticalLines: [
                                      if (nowX >= viewLeft && nowX <= viewRight)
                                        VerticalLine(
                                          x: nowX,
                                          color: scheme.primary.withAlphaFactor(
                                            0.4,
                                          ),
                                          strokeWidth: 1.0,
                                          dashArray: [4, 4],
                                          label: VerticalLineLabel(),
                                        ),
                                    ],
                                  ),
                                  lineBarsData: [
                                    // Past line — full colour
                                    if (pastSpots.length > 1)
                                      LineChartBarData(
                                        spots: pastSpots,
                                        curveSmoothness: 0.3,
                                        color: scheme.primary,
                                        barWidth: 1.2,
                                        isStrokeCapRound: true,
                                        shadow: Shadow(
                                          color: scheme.primary.withAlphaFactor(
                                            0.25,
                                          ),
                                          blurRadius: 6,
                                          offset: const Offset(0, 3),
                                        ),
                                        dotData: FlDotData(
                                          checkToShowDot: (spot, barData) =>
                                              spot.x == barData.spots.last.x,
                                          getDotPainter:
                                              (spot, percent, barData, index) =>
                                                  FlDotCirclePainter(
                                                    radius: 4,
                                                    color: scheme.primary,
                                                    strokeWidth: 2,
                                                    strokeColor: scheme.surface,
                                                  ),
                                        ),
                                        belowBarData: BarAreaData(
                                          show: true,
                                          cutOffY: minY,
                                          gradient: LinearGradient(
                                            colors: [
                                              scheme.primary.withAlphaFactor(
                                                0.35,
                                              ),
                                              scheme.primary.withAlphaFactor(
                                                0.0,
                                              ),
                                            ],
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                          ),
                                        ),
                                      ),
                                    // Future line — muted/greyed out
                                    if (futureSpots.length > 1)
                                      LineChartBarData(
                                        spots: futureSpots,
                                        color: scheme.onSurfaceVariant
                                            .withAlphaFactor(0.45),
                                        barWidth: 1.0,
                                        isStrokeCapRound: true,
                                        dashArray: [6, 4],
                                        dotData: FlDotData(
                                          checkToShowDot: (spot, barData) =>
                                              spot.x == barData.spots.last.x,
                                          getDotPainter:
                                              (spot, percent, barData, index) =>
                                                  FlDotCirclePainter(
                                                    radius: 3,
                                                    color: scheme
                                                        .onSurfaceVariant
                                                        .withAlphaFactor(0.5),
                                                    strokeWidth: 1,
                                                    strokeColor: scheme.surface,
                                                  ),
                                        ),
                                        belowBarData: BarAreaData(
                                          show: true,
                                          cutOffY: minY,
                                          gradient: LinearGradient(
                                            colors: [
                                              scheme.onSurfaceVariant
                                                  .withAlphaFactor(0.12),
                                              scheme.onSurfaceVariant
                                                  .withAlphaFactor(0.0),
                                            ],
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                          ),
                                        ),
                                      ),
                                  ],
                                  lineTouchData: LineTouchData(
                                    touchCallback:
                                        (
                                          FlTouchEvent event,
                                          LineTouchResponse? touchResponse,
                                        ) {
                                          if (!event
                                                  .isInterestedForInteractions ||
                                              touchResponse == null ||
                                              touchResponse.lineBarSpots ==
                                                  null ||
                                              touchResponse
                                                  .lineBarSpots!
                                                  .isEmpty) {
                                            if (_touchedIndex != null) {
                                              setState(
                                                () => _touchedIndex = null,
                                              );
                                            }
                                            return;
                                          }
                                          final spot =
                                              touchResponse.lineBarSpots!.first;
                                          if (_touchedIndex != spot.x) {
                                            setState(
                                              () => _touchedIndex = spot.x,
                                            );
                                          }
                                        },
                                    getTouchedSpotIndicator:
                                        (
                                          LineChartBarData barData,
                                          List<int> spotIndexes,
                                        ) {
                                          return spotIndexes.map((index) {
                                            return TouchedSpotIndicatorData(
                                              FlLine(
                                                color: scheme.primary
                                                    .withAlphaFactor(0.4),
                                                strokeWidth: 1.5,
                                                dashArray: [4, 4],
                                              ),
                                              FlDotData(
                                                getDotPainter:
                                                    (
                                                      spot,
                                                      percent,
                                                      barData,
                                                      index,
                                                    ) => FlDotCirclePainter(
                                                      radius: 4,
                                                      color: scheme.primary,
                                                      strokeWidth: 2,
                                                      strokeColor:
                                                          scheme.surface,
                                                    ),
                                              ),
                                            );
                                          }).toList();
                                        },
                                    touchTooltipData: LineTouchTooltipData(
                                      getTooltipColor: (touchedSpot) =>
                                          scheme.onSurface,
                                      getTooltipItems: (touchedSpots) {
                                        return touchedSpots
                                            .map(
                                              (spot) => LineTooltipItem(
                                                maskMoneyIfPrivate(
                                                  widget.state,
                                                  formatMoney(
                                                    Money(
                                                      amountMinor: spot.y
                                                          .toInt(),
                                                      currency: displayCurrency,
                                                    ),
                                                    widget
                                                        .state
                                                        .preferences
                                                        .locale,
                                                  ),
                                                ),
                                                Theme.of(context)
                                                    .textTheme
                                                    .labelMedium!
                                                    .copyWith(
                                                      color: scheme.surface,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                              ),
                                            )
                                            .toList();
                                      },
                                    ),
                                  ),
                                ),
                              ),
                              ?touchedDateBadge,
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
                // Legend row
                Padding(
                  padding: const EdgeInsets.only(
                    left: AppSpacing.xs,
                    right: AppSpacing.md,
                    bottom: AppSpacing.xxs,
                    top: AppSpacing.xxxs,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _LegendDot(color: scheme.primary),
                      const SizedBox(width: AppSpacing.xxs),
                      Text(
                        'Actual',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      _LegendDot(
                        color: scheme.onSurfaceVariant.withAlphaFactor(0.5),
                        dashed: true,
                      ),
                      const SizedBox(width: AppSpacing.xxs),
                      Text(
                        'Projected',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDropdown() {
    final isCustom = _period.startsWith('custom:');
    final activeCustomLabel = isCustom
        ? homeWidgetDateLabel(_period)
        : 'Custom range';
    final options = <GlassDropdownOption<String>>[
      for (final opt in standardHomeDateFilterOptions)
        if (opt == 'Custom range' || opt == 'custom')
          GlassDropdownOption(
            isCustom ? _period : 'custom',
            activeCustomLabel,
            icon: Icons.date_range_rounded,
          )
        else
          GlassDropdownOption(opt, homeWidgetDateLabel(opt)),
      if (isCustom &&
          !standardHomeDateFilterOptions.contains('Custom range') &&
          !standardHomeDateFilterOptions.contains('custom'))
        GlassDropdownOption(
          _period,
          activeCustomLabel,
          icon: Icons.date_range_rounded,
        ),
    ];
    final matchedOption = standardHomeDateFilterOptions
        .cast<String?>()
        .firstWhere((opt) {
          if (opt == null) return false;
          if (opt == _period) return true;
          final o = opt.toLowerCase().replaceAll(RegExp(r'[\s_]'), '');
          final f = _period.toLowerCase().replaceAll(RegExp(r'[\s_]'), '');
          return o == f;
        }, orElse: () => null);
    final resolvedValue = isCustom
        ? _period
        : (matchedOption ??
              (standardHomeDateFilterOptions.contains(_period)
                  ? _period
                  : 'This month'));

    return GlassDropdownPill<String>(
      scale: kHomeCornerControlScale,
      value: resolvedValue,
      options: options,
      onPrevious: () {
        final shifted =
            (resolvedValue == 'All time' ||
                resolvedValue == 'all' ||
                resolvedValue == 'allTime')
            ? shiftDateFilter('This month', -1)
            : shiftDateFilter(resolvedValue, -1);
        setState(() {
          _period = shifted;
          _scrollOffset = 0.0;
        });
      },
      onNext: () {
        final shifted =
            (resolvedValue == 'All time' ||
                resolvedValue == 'all' ||
                resolvedValue == 'allTime')
            ? 'This month'
            : shiftDateFilter(resolvedValue, 1);
        setState(() {
          _period = shifted;
          _scrollOffset = 0.0;
        });
      },
      onChanged: (value) async {
        if (value == 'Custom range' ||
            value == 'custom' ||
            value.startsWith('custom:')) {
          final initial =
              parseCustomDateRange(value) ?? parseCustomDateRange(_period);
          final picked = await showAppDateRangePicker(
            context: context,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
            initialDateRange: initial,
            helpText: 'Select date range',
          );
          if (picked != null) {
            final key = formatCustomDateRangeKey(picked);
            setState(() {
              _period = key;
              _scrollOffset = 0.0;
            });
            _savePreference(key);
          }
        } else {
          setState(() {
            _period = value;
            _scrollOffset = 0.0;
          });
          _savePreference(value);
        }
      },
      icon: Icons.calendar_month_rounded,
      semanticLabel: 'Balance trend period',
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, this.dashed = false});

  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(20, 2),
      painter: _LineLegendPainter(color: color, dashed: dashed),
    );
  }
}

class _LineLegendPainter extends CustomPainter {
  const _LineLegendPainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    if (!dashed) {
      canvas.drawLine(
        Offset(0, size.height / 2),
        Offset(size.width, size.height / 2),
        paint,
      );
    } else {
      double x = 0;
      const dashLen = 4.0;
      const gapLen = 3.0;
      while (x < size.width) {
        canvas.drawLine(
          Offset(x, size.height / 2),
          Offset(math.min(x + dashLen, size.width), size.height / 2),
          paint,
        );
        x += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(_LineLegendPainter old) =>
      old.color != color || old.dashed != dashed;
}

class CurrencyValuesHomeWidget extends ConsumerStatefulWidget {
  const CurrencyValuesHomeWidget({required this.state, super.key});

  final LedgerState state;

  @override
  ConsumerState<CurrencyValuesHomeWidget> createState() =>
      _CurrencyValuesHomeWidgetState();
}

class _CurrencyValuesHomeWidgetState
    extends ConsumerState<CurrencyValuesHomeWidget> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, double> _ratesToBase = {};

  String _baseCurrency = '';

  @override
  void initState() {
    super.initState();
    _initData();
  }

  @override
  void didUpdateWidget(CurrencyValuesHomeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.preferences.enabledCurrencies !=
            widget.state.preferences.enabledCurrencies ||
        oldWidget.state.preferences.baseCurrency !=
            widget.state.preferences.baseCurrency ||
        oldWidget.state.exchangeRates != widget.state.exchangeRates) {
      _initData();
    }
  }

  void _initData() {
    _baseCurrency = widget.state.preferences.baseCurrency.toUpperCase();
    final enabled =
        widget.state.preferences.enabledCurrencies
            .where((c) => c.toUpperCase() != _baseCurrency)
            .toList()
          ..sort();

    final allCurrencies = [_baseCurrency, ...enabled];

    final defaultCurrency = enabled.isNotEmpty ? enabled.first : _baseCurrency;

    final oldKeys = _controllers.keys.toSet();
    for (final c in allCurrencies) {
      if (!_controllers.containsKey(c)) {
        _controllers[c] = TextEditingController(
          text: c == defaultCurrency ? '1' : '',
        );
      }
    }

    for (final c in oldKeys) {
      if (!allCurrencies.contains(c)) {
        _controllers[c]?.dispose();
        _controllers.remove(c);
      }
    }

    _ratesToBase.clear();
    _ratesToBase[_baseCurrency] = 1.0;
    for (final c in enabled) {
      final matches = widget.state.exchangeRates
          .where(
            (r) =>
                r.base.toUpperCase() == c &&
                r.quote.toUpperCase() == _baseCurrency &&
                r.rate.isFinite &&
                r.rate > 0,
          )
          .toList();
      if (matches.isNotEmpty) {
        matches.sort((a, b) {
          final aDate = a.updatedAt ?? a.asOfDate;
          final bDate = b.updatedAt ?? b.asOfDate;
          return bDate.compareTo(aDate);
        });
        _ratesToBase[c] = matches.first.rate;
      } else {
        _ratesToBase[c] = 0.0;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // `_initData` can be re-triggered (e.g. by a rapid preference change)
      // before this callback runs, which may dispose/remove the controller
      // for `defaultCurrency` if it's no longer an enabled currency. Guard
      // against that instead of asserting non-null to avoid a crash.
      final controller = _controllers[defaultCurrency];
      if (controller == null) return;
      _onTextChanged(defaultCurrency, controller.text);
    });
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onTextChanged(String editedCurrency, String value) {
    final cleanValue = value.replaceAll(',', '');
    final amount = double.tryParse(cleanValue) ?? 0.0;
    final editedRate = _ratesToBase[editedCurrency] ?? 0.0;
    if (editedRate <= 0) return;

    final amountInBase = amount * editedRate;

    for (final entry in _controllers.entries) {
      final c = entry.key;
      if (c == editedCurrency) continue;

      final r = _ratesToBase[c] ?? 0.0;
      if (r <= 0) {
        entry.value.text = 'No rate';
      } else {
        final val = amountInBase / r;
        // Format to 1 decimal place to maintain simplicity, then strip trailing zeros
        var formatted = val.toStringAsFixed(1);
        if (formatted.contains('.')) {
          formatted = formatted
              .replaceAll(RegExp(r'0*$'), '')
              .replaceAll(RegExp(r'\.$'), '');
        }
        entry.value.text = formatted;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled =
        widget.state.preferences.enabledCurrencies
            .where((c) => c.toUpperCase() != _baseCurrency)
            .toList()
          ..sort();
    final allCurrencies = [_baseCurrency, ...enabled];

    final scheme = Theme.of(context).colorScheme;

    if (enabled.isEmpty) {
      return const SizedBox.shrink();
    }

    return HomeWidgetCard(
      title: 'Currency calculator',
      subtitle: 'Live conversions',
      icon: Icons.calculate_outlined,
      iconColor: scheme.primary,
      actionLabel: 'Rates',
      onAction: () => context.push('/currencies'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in allCurrencies) ...[
            Builder(
              builder: (context) {
                String? rateSubtitle;
                if (c != _baseCurrency) {
                  final r = _ratesToBase[c] ?? 0.0;
                  if (r > 0) {
                    var formatted = r.toStringAsFixed(1);
                    if (formatted.contains('.')) {
                      formatted = formatted
                          .replaceAll(RegExp(r'0*$'), '')
                          .replaceAll(RegExp(r'\.$'), '');
                    }
                    rateSubtitle = '1 $c = $formatted $_baseCurrency';
                  }
                }
                return _CalculatorRow(
                  currency: c,
                  isBase: c == _baseCurrency,
                  controller: _controllers[c]!,
                  onChanged: (val) => _onTextChanged(c, val),
                  hasRate: (_ratesToBase[c] ?? 0) > 0,
                  rateSubtitle: rateSubtitle,
                );
              },
            ),
            if (c != allCurrencies.last) const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}

class _CalculatorRow extends StatelessWidget {
  const _CalculatorRow({
    required this.currency,
    required this.isBase,
    required this.controller,
    required this.onChanged,
    required this.hasRate,
    this.rateSubtitle,
  });

  final String currency;
  final bool isBase;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool hasRate;
  final String? rateSubtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = getCurrencyInfo(currency);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: isBase
            ? scheme.tertiaryContainer.withAlphaFactor(0.3)
            : scheme.surfaceContainerHighest.withAlphaFactor(0.3),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: isBase
              ? scheme.tertiary.withAlphaFactor(0.5)
              : scheme.outlineVariant,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, child) {
                final textLen = value.text.length;
                final textTheme = Theme.of(context).textTheme;
                final baseStyle = textLen > 15
                    ? textTheme.labelSmall
                    : textLen > 11
                    ? textTheme.titleSmall
                    : textTheme.titleLarge;

                return AppGlassTextField(
                  controller: controller,
                  onChanged: onChanged,
                  enabled: hasRate,
                  textAlign: TextAlign.left,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [ThousandsSeparatorInputFormatter()],
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    filled: false,
                    fillColor: Colors.transparent,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    hintText: hasRate ? '0' : 'No rate',
                  ),
                  style: baseStyle?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: hasRate ? scheme.onSurface : scheme.error,
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  info.fullName,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: isBase ? FontWeight.bold : FontWeight.w600,
                    color: isBase ? scheme.onSurface : scheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isBase)
                  Text(
                    'Base Currency',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: scheme.tertiary),
                    textAlign: TextAlign.right,
                  )
                else if (rateSubtitle != null && rateSubtitle!.isNotEmpty)
                  Text(
                    rateSubtitle!,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                    textAlign: TextAlign.right,
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Icon(
            isBase ? Icons.account_balance_outlined : Icons.payments_outlined,
            color: isBase ? scheme.tertiary : scheme.onSurfaceVariant,
            size: 20,
          ),
        ],
      ),
    );
  }
}

class UpcomingDueHomeWidget extends ConsumerWidget {
  const UpcomingDueHomeWidget({required this.state, super.key});

  final LedgerState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedAccountId = ref.watch(homeSelectedAccountProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final period = getHomeWidgetFilter(
      state.preferences.homeWidgetFilters,
      'upcomingScheduled',
      defaultValue: 'This week',
    );
    final limitDate = homeWidgetFutureLimit(period);

    final scheduled = ref
        .watch(_homeScheduledTransactionsProvider)
        .where(
          (t) =>
              (selectedAccountId == null ||
                  t.accountId == selectedAccountId ||
                  t.counterAccountId == selectedAccountId) &&
              t.status != 'paused',
        )
        .where((t) {
          final day = DateTime(
            t.occurredAt.year,
            t.occurredAt.month,
            t.occurredAt.day,
          );
          return day.isAfter(today.subtract(const Duration(days: 1))) &&
              !day.isAfter(limitDate);
        })
        .toList();

    scheduled.sort((a, b) => a.occurredAt.compareTo(b.occurredAt));

    final dueAmount = scheduled
        .where((transaction) => expenseTypes.contains(transaction.type))
        .fold<int>(
          0,
          (sum, transaction) =>
              sum + (transactionBaseMinor(state, transaction) ?? 0),
        );

    final next = scheduled.take(4).toList();
    final overdueCount = scheduled.where((t) {
      final day = DateTime(
        t.occurredAt.year,
        t.occurredAt.month,
        t.occurredAt.day,
      );
      return day.isBefore(today);
    }).length;
    final dueTodayCount = scheduled.where((t) {
      final day = DateTime(
        t.occurredAt.year,
        t.occurredAt.month,
        t.occurredAt.day,
      );
      return day.isAtSameMomentAs(today);
    }).length;

    return HomeWidgetCard(
      title: 'Upcoming & due',
      subtitle: overdueCount > 0
          ? '$overdueCount overdue · $dueTodayCount due today'
          : dueTodayCount > 0
          ? '$dueTodayCount payment${dueTodayCount > 1 ? 's' : ''} due today'
          : 'Scheduled payments and bills',
      icon: Icons.event_available_outlined,
      iconColor: Theme.of(context).colorScheme.primary,
      actionLabel: 'Open',
      onAction: () => context.push('/recurring'),
      dateFilter: period,
      dateFilterOptions: futureHomeDateFilterOptions,
      onDateFilterChanged: (value) {
        final newFilters = Map<String, String>.from(
          state.preferences.homeWidgetFilters,
        );
        newFilters['upcomingScheduled'] = value;
        ref
            .read(ledgerProvider.notifier)
            .updatePreferencesWith(
              (livePreferences) =>
                  livePreferences.copyWith(homeWidgetFilters: newFilters),
            );
      },
      child: GlassMaterializeSwitcher(
        duration: const Duration(milliseconds: 320),
        child: KeyedSubtree(
          key: ValueKey(
            'upcoming_${selectedAccountId ?? "all"}_${scheduled.length}',
          ),
          child: Column(
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: HomeMetricTile(
                        label: 'Due soon',
                        value: '${scheduled.length}',
                        icon: Icons.event_busy_outlined,
                        tone: overdueCount > 0
                            ? MetricTone.danger
                            : scheduled.isEmpty
                            ? MetricTone.standard
                            : MetricTone.positive,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: HomeMetricTile(
                        label: 'Amount',
                        value: maskMoneyIfPrivate(
                          state,
                          _formatDisplayBaseMoney(state, dueAmount),
                        ),
                        icon: Icons.payments_outlined,
                        tone: overdueCount > 0
                            ? MetricTone.danger
                            : MetricTone.standard,
                      ),
                    ),
                  ],
                ),
              ),
              if (next.isEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                const EmptyState(
                  icon: Icons.event_available_outlined,
                  title: 'No scheduled records yet.',
                  body: 'Scheduled payments and bills will appear here.',
                ),
              ] else ...[
                const SizedBox(height: AppSpacing.sm),
                for (final transaction in next) ...[
                  _UpcomingTransactionRow(
                    state: state,
                    transaction: transaction,
                    today: today,
                    onTap: () => context.push('/recurring/${transaction.id}'),
                  ),
                  if (transaction != next.last)
                    const SizedBox(height: AppSpacing.xxs),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UpcomingTransactionRow extends StatelessWidget {
  const _UpcomingTransactionRow({
    required this.state,
    required this.transaction,
    required this.today,
    required this.onTap,
  });

  final LedgerState state;
  final TransactionRecord transaction;
  final DateTime today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final category = categoryById(state, transaction.categoryId);
    final account = accountById(state, transaction.accountId);
    final dueDay = DateTime(
      transaction.occurredAt.year,
      transaction.occurredAt.month,
      transaction.occurredAt.day,
    );
    final daysUntilDue = DateTime.utc(
      dueDay.year,
      dueDay.month,
      dueDay.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    final isOverdue = daysUntilDue < 0;
    final isToday = daysUntilDue == 0;

    final (badgeText, badgeColor, badgeTextColor) = switch (daysUntilDue) {
      < 0 => ('OVERDUE', scheme.errorContainer, scheme.onErrorContainer),
      0 => ('TODAY', scheme.errorContainer, scheme.onErrorContainer),
      1 => (
        'TOMORROW',
        AppContrast.tint(scheme.warning, scheme.surface, 0.16),
        AppContrast.glyphOn(
          scheme.warning,
          AppContrast.tint(scheme.warning, scheme.surface, 0.16),
        ),
      ),
      _ => (
        'IN ${daysUntilDue}D',
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };

    final title =
        (transaction.name != null && transaction.name!.trim().isNotEmpty)
        ? transaction.name!.trim()
        : (category?.name.trim().isNotEmpty == true)
        ? category!.name.trim()
        : (account?.name ?? 'Scheduled');

    final isExpense = expenseTypes.contains(transaction.type);
    final signedPrefix = isExpense
        ? '-'
        : (transaction.type == 'income' ? '+' : '');
    final amountText =
        '$signedPrefix${formatMoney(transaction.amount, state.preferences.locale)}';
    final titleStyle = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(fontWeight: FontWeight.w700);
    final badgeStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 10, // ui-guard: allow compact badge font
      fontWeight: FontWeight.w800,
      letterSpacing: 0.5,
      color: badgeTextColor,
    );
    final accountStyle = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: scheme.onSurfaceVariant);
    final amountStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w800,
      color: isExpense
          ? scheme.error
          : (transaction.type == 'income' ? scheme.positive : scheme.onSurface),
    );

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: (isOverdue || isToday)
              ? scheme.error.withValues(alpha: 0.06)
              : scheme.surfaceContainerLow.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(
            color: (isOverdue || isToday)
                ? scheme.error.withValues(alpha: 0.3)
                : scheme.outlineVariant.withValues(alpha: 0.3),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final painter = TextPainter(
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              locale: Localizations.maybeLocaleOf(context),
            );
            double widthOf(String text, TextStyle? style) {
              painter.text = TextSpan(
                text: text,
                style: DefaultTextStyle.of(context).style.merge(style),
              );
              painter.layout();
              return painter.width;
            }

            final badgeWidth = widthOf(badgeText, badgeStyle) + 12;
            final detailsWidth = math.max(
              widthOf(title, titleStyle),
              badgeWidth +
                  (account == null
                      ? 0
                      : AppSpacing.xs + widthOf(account.name, accountStyle)),
            );
            final amountWidth = widthOf(
              maskMoneyIfPrivate(state, amountText),
              amountStyle,
            );
            painter.dispose();
            final stacked =
                36 + AppSpacing.sm * 2 + detailsWidth + amountWidth >
                constraints.maxWidth;

            final details = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: titleStyle),
                const SizedBox(height: 2),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Text(badgeText, style: badgeStyle),
                    ),
                    if (account != null)
                      Text(account.name, style: accountStyle),
                  ],
                ),
              ],
            );
            final amount = PrivacyText(amountText, style: amountStyle);

            return Row(
              crossAxisAlignment: stacked
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: categoryColor(
                      category,
                      context,
                    ).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  child: Icon(
                    category != null
                        ? categoryIcon(category)
                        : transactionIcon(transaction),
                    size: 20,
                    color: categoryColor(category, context),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            details,
                            const SizedBox(height: AppSpacing.xxs),
                            amount,
                          ],
                        )
                      : details,
                ),
                if (!stacked) ...[const SizedBox(width: AppSpacing.sm), amount],
              ],
            );
          },
        ),
      ),
    );
  }
}

class AccountGroupsHomeWidget extends StatelessWidget {
  const AccountGroupsHomeWidget({required this.state, super.key});

  final LedgerState state;

  @override
  Widget build(BuildContext context) {
    final allGroups = _accountGroupSummaries(state);
    final groups = allGroups.take(5).toList();
    final scheme = Theme.of(context).colorScheme;
    final totalAccounts = allGroups.fold<int>(0, (sum, g) => sum + g.count);
    final largest = groups.fold<int>(
      0,
      (max, g) =>
          g.balance.amountMinor.abs() > max ? g.balance.amountMinor.abs() : max,
    );
    return HomeWidgetCard(
      title: 'Account groups',
      subtitle: groups.isEmpty
          ? null
          : '$totalAccounts ${totalAccounts == 1 ? 'account' : 'accounts'} '
                'in ${allGroups.length} '
                '${allGroups.length == 1 ? 'group' : 'groups'}',
      icon: Icons.account_tree_outlined,
      iconColor: scheme.primary,
      child: groups.isEmpty
          ? const EmptyState(
              icon: Icons.account_tree_outlined,
              title: 'No accounts yet',
              body: 'Groups appear after accounts are restored or added.',
            )
          : Column(
              children: [
                for (final (index, group) in groups.indexed)
                  Padding(
                    padding: EdgeInsets.only(
                      top: index == 0 ? 0 : AppSpacing.md,
                    ),
                    child: _AccountGroupRow(
                      group: group,
                      share: largest == 0
                          ? 0
                          : group.balance.amountMinor.abs() / largest,
                      amountLabel: maskMoneyIfPrivate(
                        state,
                        formatMoney(group.balance, state.preferences.locale),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _AccountGroupRow extends StatelessWidget {
  const _AccountGroupRow({
    required this.group,
    required this.share,
    required this.amountLabel,
  });

  final _AccountGroupSummary group;
  final double share;
  final String amountLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final negative = group.balance.amountMinor < 0;
    final tone = negative ? scheme.error : positiveTone(context);
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          child: Icon(accountTypeIcon(group.type), size: 20, color: tone),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      group.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: MaskedAmountText(
                        amountLabel,
                        maxLines: 1,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: tone,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxs),
              Row(
                children: [
                  Text(
                    group.count == 1 ? '1 account' : '${group.count} accounts',
                    maxLines: 1,
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: HomeLiveProgressBar(
                      progress: share.clamp(0.0, 1.0),
                      color: tone,
                      height: 8,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class TopCategoriesHomeWidget extends ConsumerWidget {
  const TopCategoriesHomeWidget({
    required this.state,
    required this.onTabSelected,
    super.key,
  });

  final LedgerState state;
  final ValueChanged<int> onTabSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = getHomeWidgetFilter(
      state.preferences.homeWidgetFilters,
      'topCategories',
    );
    final range = homeWidgetDateRange(period);
    final items = _categoryTotals(
      state,
      income: false,
      range: range,
      net: true,
    );
    return _CategoryListWidget(
      state: state,
      title: 'Categories',
      icon: Icons.category_outlined,
      iconColor: Theme.of(context).colorScheme.primary,
      actionLabel: 'Records',
      onOpenHistory: (categoryIds) => openHistoryFromWidget(
        ref,
        onTabSelected,
        period: period,
        categoryIds: categoryIds,
      ),
      items: items,
      period: period,
      onPeriodChanged: (val) {
        final newFilters = Map<String, String>.from(
          state.preferences.homeWidgetFilters,
        );
        newFilters['topCategories'] = val;
        ref
            .read(ledgerProvider.notifier)
            .updatePreferencesWith(
              (livePreferences) =>
                  livePreferences.copyWith(homeWidgetFilters: newFilters),
            );
      },
    );
  }
}

class _CategoryListWidget extends ConsumerStatefulWidget {
  const _CategoryListWidget({
    required this.state,
    required this.title,
    required this.icon,
    required this.iconColor,
    required this.actionLabel,
    required this.onOpenHistory,
    required this.items,
    required this.period,
    required this.onPeriodChanged,
  });

  final LedgerState state;
  final String title;
  final IconData icon;
  final Color iconColor;
  final String actionLabel;

  /// Opens History for the widget period; an empty set means every category.
  final ValueChanged<Set<String>> onOpenHistory;
  final List<_CategoryTotal> items;
  final String period;
  final ValueChanged<String> onPeriodChanged;

  @override
  ConsumerState<_CategoryListWidget> createState() =>
      _CategoryListWidgetState();
}

class _CategoryListWidgetState extends ConsumerState<_CategoryListWidget> {
  final Set<String> _expandedCategoryIds = {};

  void _onSelectCategory(Set<String> categoryIds) =>
      widget.onOpenHistory(categoryIds);

  @override
  Widget build(BuildContext context) {
    final total = widget.items.fold<int>(
      0,
      (sum, item) => sum + item.amountMinor.abs(),
    );
    return RepaintBoundary(
      child: HomeWidgetCard(
        title: widget.title,
        icon: widget.icon,
        iconColor: widget.iconColor,
        actionLabel: widget.actionLabel,
        onAction: () => widget.onOpenHistory(const {}),
        dateFilter: widget.period,
        onDateFilterChanged: widget.onPeriodChanged,
        child: widget.items.isEmpty
            ? const EmptyState(
                icon: Icons.category_outlined,
                title: 'No matching records for this period.',
                body: 'Try another period.',
              )
            : Column(
                children: [
                  for (final item in widget.items) ...[
                    _CategoryItemWidget(
                      item: item,
                      totalSpend: total,
                      state: widget.state,
                      isExpanded: _expandedCategoryIds.contains(
                        item.categoryId,
                      ),
                      onToggleExpand: () {
                        setState(() {
                          if (_expandedCategoryIds.contains(item.categoryId)) {
                            _expandedCategoryIds.remove(item.categoryId);
                          } else {
                            _expandedCategoryIds.add(item.categoryId);
                          }
                        });
                      },
                      onSelectCategory: _onSelectCategory,
                    ),
                    if (item != widget.items.last)
                      const SizedBox(height: AppSpacing.sm),
                  ],
                ],
              ),
      ),
    );
  }
}

class _CategoryItemWidget extends StatelessWidget {
  const _CategoryItemWidget({
    required this.item,
    required this.totalSpend,
    required this.state,
    required this.isExpanded,
    required this.onToggleExpand,
    required this.onSelectCategory,
  });

  final _CategoryTotal item;
  final int totalSpend;
  final LedgerState state;
  final bool isExpanded;
  final VoidCallback onToggleExpand;
  final ValueChanged<Set<String>> onSelectCategory;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasChildren = item.subcategories.isNotEmpty;
    final netTone = item.amountMinor > 0 ? positiveTone(context) : scheme.error;
    final progress = totalSpend == 0
        ? 0.0
        : (item.amountMinor.abs() / totalSpend.abs()).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          container: true,
          expanded: hasChildren ? isExpanded : null,
          child: InkWell(
            onTap: hasChildren
                ? onToggleExpand
                : () => onSelectCategory(item.allCategoryIds),
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: Container(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.all(AppSpacing.xxs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: netTone,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      PrivacyText(
                        item.amountMinor > 0
                            ? '+${formatMoney(_displayBaseMoney(state, item.amountMinor), state.preferences.locale)}'
                            : formatMoney(
                                _displayBaseMoney(state, item.amountMinor),
                                state.preferences.locale,
                              ),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: netTone,
                        ),
                      ),
                      if (hasChildren) ...[
                        const SizedBox(width: AppSpacing.xxs),
                        Icon(
                          isExpanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                      ] else ...[
                        const SizedBox(width: AppSpacing.xxs),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant.withAlphaFactor(0.5),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  HomeLiveProgressBar(
                    progress: progress,
                    color: netTone,
                    height: 8,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (hasChildren && isExpanded) ...[
          Container(
            margin: const EdgeInsets.only(
              left: AppSpacing.md,
              top: AppSpacing.xxs,
              bottom: AppSpacing.xxs,
            ),
            padding: const EdgeInsets.only(left: AppSpacing.sm),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: netTone.withAlphaFactor(0.35),
                  width: 2,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: () => onSelectCategory(item.allCategoryIds),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: kMinInteractiveDimension,
                    ),
                    alignment: AlignmentDirectional.centerStart,
                    padding: const EdgeInsets.all(AppSpacing.xxs),
                    child: Row(
                      children: [
                        Icon(
                          Icons.filter_list_rounded,
                          size: 14,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: AppSpacing.xxs),
                        Expanded(
                          child: Text(
                            'All ${item.label}',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
                for (final sub in item.subcategories) ...[
                  InkWell(
                    onTap: () => onSelectCategory(sub.allCategoryIds),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: Container(
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                      ),
                      alignment: AlignmentDirectional.centerStart,
                      padding: const EdgeInsets.all(AppSpacing.xxs),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: sub.amountMinor > 0
                                      ? positiveTone(context)
                                      : scheme.error,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xxs),
                              Expanded(
                                child: Text(
                                  sub.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              PrivacyText(
                                '${sub.amountMinor > 0 ? '+' : ''}${formatMoney(_displayBaseMoney(state, sub.amountMinor), state.preferences.locale)}',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: sub.amountMinor > 0
                                          ? positiveTone(context)
                                          : scheme.error,
                                    ),
                              ),
                              const SizedBox(width: AppSpacing.xxs),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: scheme.onSurfaceVariant.withAlphaFactor(
                                  0.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          HomeLiveProgressBar(
                            progress: () {
                              final subAbsTotal = item.subcategories.fold<int>(
                                0,
                                (sum, entry) => sum + entry.amountMinor.abs(),
                              );
                              if (subAbsTotal == 0) return 0.0;
                              return (sub.amountMinor.abs() / subAbsTotal)
                                  .clamp(0.0, 1.0);
                            }(),
                            color:
                                (sub.amountMinor > 0
                                        ? positiveTone(context)
                                        : scheme.error)
                                    .withAlphaFactor(0.8),
                            height: 6,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

Money _displayBaseMoney(LedgerState state, int amountMinor) {
  return convertMoneyForDisplay(
    state,
    Money(amountMinor: amountMinor, currency: state.preferences.baseCurrency),
  );
}

Money _displayMoney(LedgerState state, Money money) {
  return convertMoneyForDisplay(state, money);
}

String _formatDisplayBaseMoney(LedgerState state, int amountMinor) {
  return formatMoney(
    _displayBaseMoney(state, amountMinor),
    state.preferences.locale,
  );
}

int _displayAccountBalanceMinor(
  LedgerState state,
  Account account, {
  bool absolute = false,
  Map<String, Money>? balances,
}) {
  final balance = _displayMoney(
    state,
    balances == null
        ? accountBalance(state, account)
        : accountBalanceFromMap(balances, account),
  );
  return absolute ? balance.amountMinor.abs() : balance.amountMinor;
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile({
    required this.state,
    required this.account,
    required this.balances,
    this.reserveSecondaryLine = false,
  });

  final LedgerState state;
  final Account account;
  final Map<String, Money> balances;
  final bool reserveSecondaryLine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = accountDisplayColor(account);
    final foreground = _legibleForegroundFor(color);
    final nativeBalance = accountBalanceFromMap(balances, account);
    final isForeignCurrency =
        nativeBalance.currency.toUpperCase() !=
        state.preferences.displayCurrency.toUpperCase();
    final labels = _accountTileLabels(state, account, balances);
    final primaryLabel = labels.primary;
    final secondaryLabel = labels.secondary;
    final secondaryStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: foreground == Colors.white
          ? Colors.white.withValues(alpha: 0.85)
          : foreground.withValues(alpha: 0.75),
      height: 1.1,
      fontWeight: FontWeight.w600,
    );

    final isSelected = ref.watch(homeSelectedAccountProvider) == account.id;
    final amountStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: foreground == Colors.white ? Colors.white : foreground,
      height: 1.1,
      letterSpacing: -0.3,
      fontWeight: FontWeight.w900,
    );
    Widget amount() => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: PrivacyText(primaryLabel, maxLines: 1, style: amountStyle),
    );

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        splashFactory: InkRipple.splashFactory,
        splashColor: foreground.withValues(alpha: 0.35),
        highlightColor: foreground.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: () {
          final current = ref.read(homeSelectedAccountProvider);
          if (current == account.id) {
            ref.read(homeSelectedAccountProvider.notifier).state = null;
          } else {
            ref.read(homeSelectedAccountProvider.notifier).state = account.id;
          }
        },
        child: Container(
          // A fixed `height` clips/overflows once accessibility text scaling
          // makes the name/balance/currency rows taller than the tile; a
          // `minHeight` lets the tile grow instead (each grid row stretches
          // its tiles to the tallest one, so this is safe here).
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(AppRadii.md),
            boxShadow: isDark
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.32),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
            border: isSelected
                ? Border.all(color: foreground, width: 2.2)
                : Border.all(
                    color: foreground.withValues(alpha: isDark ? 0.35 : 0.22),
                    width: 0.8,
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Icon(
                    accountIcon(account),
                    color: foreground == Colors.white
                        ? Colors.white.withValues(alpha: 0.92)
                        : foreground.withValues(alpha: 0.88),
                    size: 13,
                  ),
                  const SizedBox(width: AppSpacing.xxxs),
                  Expanded(
                    child: _SingleLineAccountName(
                      name: account.name,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: foreground,
                        height: 1.1,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  if (isSelected) ...[
                    Icon(
                      Icons.check_circle_rounded,
                      color: foreground,
                      size: 13,
                    ),
                    const SizedBox(width: AppSpacing.xxxs),
                  ],
                  if (isForeignCurrency)
                    Container(
                      // No vertical padding: the badge must never be taller
                      // than the name line, or foreign-currency tiles grow.
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xxs,
                      ),
                      decoration: BoxDecoration(
                        color: foreground == Colors.white
                            ? Colors.white.withValues(alpha: 0.22)
                            : foreground.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        border: Border.all(
                          color: foreground == Colors.white
                              ? Colors.white.withValues(alpha: 0.38)
                              : foreground.withValues(alpha: 0.20),
                          width: 0.5,
                        ),
                      ),
                      child: Text(
                        nativeBalance.currency,
                        maxLines: 1,
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: foreground,
                          height: 1.0,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxxs),
              // Amounts are never ellipsized; an unusually long figure scales
              // down slightly so the tile stays on one line.
              if (secondaryLabel != null) ...[
                amount(),
                PrivacyText(
                  secondaryLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: secondaryStyle,
                ),
              ] else if (reserveSecondaryLine)
                // Single-currency tiles centre their amount in the space the
                // secondary line reserves so it doesn't hug the name.
                Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [
                    ExcludeSemantics(
                      child: Opacity(
                        opacity: 0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(' ', maxLines: 1, style: amountStyle),
                            Text(' ', maxLines: 1, style: secondaryStyle),
                          ],
                        ),
                      ),
                    ),
                    amount(),
                  ],
                )
              else
                amount(),
            ],
          ),
        ),
      ),
    );
  }
}

class _SingleLineAccountName extends StatelessWidget {
  const _SingleLineAccountName({required this.name, required this.style});

  final String name;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final metrics = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final height = metrics.height;
    metrics.dispose();

    return Semantics(
      label: name,
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size(0, height),
          painter: _AccountNamePainter(
            name: name,
            style: style,
            textDirection: textDirection,
            textScaler: textScaler,
          ),
        ),
      ),
    );
  }
}

class _AccountNamePainter extends CustomPainter {
  const _AccountNamePainter({
    required this.name,
    required this.style,
    required this.textDirection,
    required this.textScaler,
  });

  final String name;
  final TextStyle? style;
  final ui.TextDirection textDirection;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
      ellipsis: '..',
    )..layout(maxWidth: size.width);
    painter.paint(canvas, Offset.zero);
    painter.dispose();
  }

  @override
  bool shouldRepaint(_AccountNamePainter oldDelegate) =>
      name != oldDelegate.name ||
      style != oldDelegate.style ||
      textDirection != oldDelegate.textDirection ||
      textScaler != oldDelegate.textScaler;
}

({String primary, String? secondary}) _accountTileLabels(
  LedgerState state,
  Account account,
  Map<String, Money> balances,
) {
  final locale = state.preferences.locale;
  final nativeBalance = accountBalanceFromMap(balances, account);
  final primary = formatMoney(
    convertMoneyForDisplay(state, nativeBalance),
    locale,
  );
  if (account.type == 'cash') {
    final breakdown = cashCurrencyBalancesForAccount(state, account);
    // A breakdown holding only the display currency repeats the primary.
    final repeatsPrimary =
        breakdown.length == 1 &&
        breakdown.single.currency.toUpperCase() ==
            state.preferences.displayCurrency.toUpperCase();
    return (
      primary: primary,
      secondary: breakdown.isEmpty || repeatsPrimary
          ? null
          : breakdown.map((m) => formatMoney(m, locale)).join(' | '),
    );
  }
  final isForeignCurrency =
      nativeBalance.currency.toUpperCase() !=
      state.preferences.displayCurrency.toUpperCase();
  return (
    primary: primary,
    secondary: isForeignCurrency ? formatMoney(nativeBalance, locale) : null,
  );
}

Color _legibleForegroundFor(Color background) {
  const light = Colors.white;
  const dark = Colors.black;
  return _contrastRatio(background, light) >= _contrastRatio(background, dark)
      ? light
      : dark;
}

double _contrastRatio(Color first, Color second) {
  final firstLuminance = first.computeLuminance();
  final secondLuminance = second.computeLuminance();
  final lighter = math.max(firstLuminance, secondLuminance);
  final darker = math.min(firstLuminance, secondLuminance);
  return (lighter + 0.05) / (darker + 0.05);
}

List<_AccountGroupSummary> _accountGroupSummaries(LedgerState state) {
  final byType = <String, ({int count, int amountMinor})>{};
  final balancesMap = accountBalanceMap(state);
  for (final account in state.accounts.where(
    (account) => !account.isArchived && !account.isDeleted,
  )) {
    final balance = _displayAccountBalanceMinor(
      state,
      account,
      balances: balancesMap,
    );
    final current = byType[account.type] ?? (count: 0, amountMinor: 0);
    byType[account.type] = (
      count: current.count + 1,
      amountMinor: current.amountMinor + balance,
    );
  }
  final groups = byType.entries
      .map(
        (entry) => _AccountGroupSummary(
          type: entry.key,
          label: accountTypeLabel(entry.key),
          count: entry.value.count,
          balance: Money(
            amountMinor: entry.value.amountMinor,
            currency: state.preferences.displayCurrency,
          ),
        ),
      )
      .toList();
  groups.sort((left, right) {
    final balanceCompare = right.balance.amountMinor.abs().compareTo(
      left.balance.amountMinor.abs(),
    );
    return balanceCompare == 0
        ? left.label.compareTo(right.label)
        : balanceCompare;
  });
  return groups;
}

class _CategoryBucket {
  _CategoryBucket({required this.id, required this.label, this.color});

  final String id;
  final String label;
  final Color? color;
  int totalAmountMinor = 0;
  int directAmountMinor = 0;
  final Map<String, _SubcategoryEntry> subTotals = {};
  final Set<String> categoryIds = {};
}

class _SubcategoryEntry {
  _SubcategoryEntry({
    required this.id,
    required this.label,
    required this.amountMinor,
    this.color,
  });

  final String id;
  final String label;
  int amountMinor;
  final Color? color;
}

List<_CategoryTotal> _categoryTotals(
  LedgerState state, {
  required bool income,
  DateTimeRange? range,
  bool net = false,
}) {
  final now = DateTime.now();
  final start = range?.start ?? DateTime(now.year, now.month);
  final end = range?.end ?? DateTime(now.year, now.month + 1);
  final rootBuckets = <String, _CategoryBucket>{};

  // Split records count once per line, under each line's category.
  for (final transaction in expandSplitRecords(state.transactions)) {
    if (!isPostedRecord(transaction)) continue;
    if (transaction.isExcludedFromReports) continue;
    if (transaction.occurredAt.isBefore(start) ||
        !transaction.occurredAt.isBefore(end)) {
      continue;
    }
    final isIncome = incomeTypes.contains(transaction.type);
    final isExpense = expenseTypes.contains(transaction.type);
    if (net) {
      if (!isIncome && !isExpense) continue;
    } else {
      if (income && !isIncome) continue;
      if (!income && !isExpense) continue;
    }

    final category = categoryById(state, transaction.categoryId);
    final rawAmount = transactionBaseMinor(state, transaction);
    if (rawAmount == null) continue;
    final amount = net ? (isIncome ? rawAmount : -rawAmount) : rawAmount;

    if (category == null) {
      final bucket = rootBuckets.putIfAbsent(
        '__uncategorized__',
        () => _CategoryBucket(id: '__uncategorized__', label: 'Uncategorized'),
      );
      bucket.totalAmountMinor += amount;
      bucket.categoryIds.add('__uncategorized__');
    } else {
      final root = rootCategoryFor(state, category);
      final bucket = rootBuckets.putIfAbsent(
        root.id,
        () => _CategoryBucket(id: root.id, label: root.name, color: root.color),
      );
      bucket.totalAmountMinor += amount;
      bucket.categoryIds.add(root.id);
      bucket.categoryIds.add(category.id);

      if (category.id != root.id) {
        // Deeper levels roll into the root's direct child, so tapping it in
        // History (which includes subcategories) shows the same records.
        var child = category;
        while (child.parentId != null && child.parentId != root.id) {
          final parent = categoryById(state, child.parentId);
          if (parent == null) break;
          child = parent;
        }
        final currentSub = bucket.subTotals[child.id];
        if (currentSub != null) {
          currentSub.amountMinor += amount;
        } else {
          bucket.subTotals[child.id] = _SubcategoryEntry(
            id: child.id,
            label: child.name,
            amountMinor: amount,
            color: child.color ?? root.color,
          );
        }
      } else {
        bucket.directAmountMinor += amount;
      }
    }
  }

  final items = <_CategoryTotal>[];
  for (final b in rootBuckets.values) {
    final subList = <_CategoryTotal>[];
    if (b.subTotals.isNotEmpty) {
      for (final sub in b.subTotals.values) {
        subList.add(
          _CategoryTotal(
            categoryId: sub.id,
            label: sub.label,
            amountMinor: sub.amountMinor,
            color: sub.color,
            allCategoryIds: {sub.id},
          ),
        );
      }
      if (b.directAmountMinor != 0) {
        subList.add(
          _CategoryTotal(
            categoryId: b.id,
            label: '${b.label} (Direct)',
            amountMinor: b.directAmountMinor,
            color: b.color,
            allCategoryIds: {'$kExactCategoryFilterPrefix${b.id}'},
          ),
        );
      }
      subList.sort(
        (a, b) => b.amountMinor.abs().compareTo(a.amountMinor.abs()),
      );
    }

    items.add(
      _CategoryTotal(
        categoryId: b.id,
        label: b.label,
        amountMinor: b.totalAmountMinor,
        color: b.color,
        subcategories: subList,
        allCategoryIds: b.categoryIds,
      ),
    );
  }

  items.sort(
    (left, right) => right.amountMinor.abs().compareTo(left.amountMinor.abs()),
  );
  return items;
}

final Map<String, DateFormat> _shortDateFormatCache = <String, DateFormat>{};

String _shortDate(DateTime date, String locale) {
  final formatter = _shortDateFormatCache.putIfAbsent(
    locale,
    () => DateFormat('d MMM', locale),
  );
  return formatter.format(date);
}

class _AccountGroupSummary {
  const _AccountGroupSummary({
    required this.type,
    required this.label,
    required this.count,
    required this.balance,
  });

  final String type;
  final String label;
  final int count;
  final Money balance;
}

class _CategoryTotal {
  const _CategoryTotal({
    required this.categoryId,
    required this.label,
    required this.amountMinor,
    this.color,
    this.subcategories = const [],
    this.allCategoryIds = const {},
  });

  final String categoryId;
  final String label;
  final int amountMinor;
  final Color? color;
  final List<_CategoryTotal> subcategories;
  final Set<String> allCategoryIds;
}

class DashboardCard extends StatelessWidget {
  const DashboardCard({required this.child, this.onTap, super.key});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isAmoled = AppSurfaces.isAmoled(context);
    final inner = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: child,
      ),
    );

    if (isAmoled) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: AppSurfaces.panel(context),
        child: inner,
      );
    }

    return GlassContainer.card(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(AppSpacing.lg),
      shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
      quality: GlassQuality.standard,
      child: inner,
    );
  }
}

class CreditUtilizationWidget extends ConsumerWidget {
  const CreditUtilizationWidget({required this.state, super.key});
  final LedgerState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // Exclude loans as requested
    final creditAccounts = state.accounts
        .where(
          (a) => (a.type == 'credit_card' || a.type == 'card') && !a.isArchived,
        )
        .toList();
    final balances = accountBalanceMap(state);

    final accountMetrics =
        creditAccounts
            .map((acc) {
              final convertedBal = tryConvertMoney(
                state,
                accountBalanceFromMap(balances, acc),
                state.preferences.displayCurrency,
              );
              if (convertedBal == null) return null;
              final rawBal = convertedBal.amountMinor;
              final balForDisplay = rawBal.abs();
              final debt = rawBal < 0 ? -rawBal : 0;

              final convertedLimit = acc.creditLimit != null
                  ? tryConvertMoney(
                      state,
                      acc.creditLimit!,
                      state.preferences.displayCurrency,
                    )
                  : null;
              final limit = convertedLimit?.amountMinor ?? 0;
              final util = limit > 0 ? (debt / limit) : 0.0;
              return (
                account: acc,
                balForDisplay: balForDisplay,
                debt: debt,
                limit: limit,
                util: util,
                hasLimit: limit > 0,
              );
            })
            .whereType<
              ({
                Account account,
                int balForDisplay,
                int debt,
                int limit,
                double util,
                bool hasLimit,
              })
            >()
            .where((metric) => metric.util > 0)
            .toList()
          ..sort((a, b) {
            // Sort by utilisation descending: highest percentage first
            if (a.hasLimit && !b.hasLimit) {
              return a.util > 0 ? -1 : 1;
            }
            if (!a.hasLimit && b.hasLimit) {
              return b.util > 0 ? 1 : -1;
            }
            final utilComp = b.util.compareTo(a.util);
            if (utilComp != 0) return utilComp;
            final debtComp = b.debt.compareTo(a.debt);
            if (debtComp != 0) return debtComp;
            return a.account.name.compareTo(b.account.name);
          });

    var totalLimit = 0;
    var totalUsed = 0;
    for (final acc in creditAccounts) {
      if (acc.creditLimit == null) continue;
      final convertedLimit = tryConvertMoney(
        state,
        acc.creditLimit!,
        state.preferences.displayCurrency,
      );
      final convertedBal = tryConvertMoney(
        state,
        accountBalanceFromMap(balances, acc),
        state.preferences.displayCurrency,
      );
      if (convertedLimit == null || convertedBal == null) continue;
      final limit = convertedLimit.amountMinor;
      if (limit <= 0) continue;
      final raw = convertedBal.amountMinor;
      totalLimit += limit;
      totalUsed += raw < 0 ? -raw : 0;
    }
    String money(int minor) => formatMoney(
      Money(amountMinor: minor, currency: state.preferences.displayCurrency),
      state.preferences.locale,
    );

    return RepaintBoundary(
      child: HomeWidgetCard(
        title: 'Credit utilization',
        subtitle: 'Which credit cards am I using the most?',
        icon: Icons.credit_score_outlined,
        iconColor: scheme.primary,
        actionLabel: 'Cards',
        onAction: () => context.push('/cards'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (totalLimit > 0)
              _TotalCreditSummary(
                used: totalUsed,
                limit: totalLimit,
                usedLabel: money(totalUsed),
                limitLabel: money(totalLimit),
                availableLabel: money(
                  (totalLimit - totalUsed).clamp(0, totalLimit),
                ),
              ),
            if (accountMetrics.isEmpty) ...[
              if (totalLimit > 0) const SizedBox(height: AppSpacing.md),
              EmptyState(
                icon: Icons.credit_card_outlined,
                title: creditAccounts.isEmpty
                    ? 'No credit accounts.'
                    : 'No credit cards in use.',
                body: creditAccounts.isEmpty
                    ? 'Credit cards you add will appear here.'
                    : 'Cards with zero utilization are hidden.',
              ),
            ],
            for (final (index, metric) in accountMetrics.indexed)
              Padding(
                padding: EdgeInsets.only(
                  top: index > 0 || totalLimit > 0 ? AppSpacing.lg : 0,
                ),
                child: _CreditCardUtilizationRow(
                  name: metric.account.name,
                  util: metric.util,
                  hasLimit: metric.hasLimit,
                  color: metric.account.color ?? scheme.primary,
                  balanceLabel: 'Balance ${money(metric.balForDisplay)}',
                  limitLabel:
                      'Limit ${metric.hasLimit ? money(metric.limit) : 'Not set'}',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Color _utilizationColor(ColorScheme scheme, double util) {
  if (util >= 0.7) return scheme.error;
  if (util >= 0.3) return scheme.warning;
  return scheme.primary;
}

class _CreditCardUtilizationRow extends StatelessWidget {
  const _CreditCardUtilizationRow({
    required this.name,
    required this.util,
    required this.hasLimit,
    required this.color,
    required this.balanceLabel,
    required this.limitLabel,
  });

  final String name;
  final double util;
  final bool hasLimit;
  final Color color;
  final String balanceLabel;
  final String limitLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              hasLimit ? '${(util * 100).round()}%' : 'N/A',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
                color: hasLimit ? _utilizationColor(scheme, util) : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        HomeLiveProgressBar(
          progress: hasLimit ? util.clamp(0.0, 1.0) : 0.0,
          color: color,
          height: 6,
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: PrivacyText(
                balanceLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: meta,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: PrivacyText(
                limitLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: meta,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Combined utilisation across every credit card that has a limit.
class _TotalCreditSummary extends StatelessWidget {
  const _TotalCreditSummary({
    required this.used,
    required this.limit,
    required this.usedLabel,
    required this.limitLabel,
    required this.availableLabel,
  });

  final int used;
  final int limit;
  final String usedLabel;
  final String limitLabel;
  final String availableLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final util = limit > 0 ? used / limit : 0.0;
    final color = _utilizationColor(scheme, util);
    return Container(
      key: const ValueKey('credit-utilization-total'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total credit used',
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    PrivacyText(
                      '$usedLabel of $limitLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${(util * 100).round()}%',
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          HomeLiveProgressBar(
            progress: util.clamp(0.0, 1.0),
            color: color,
            height: 10,
          ),
          const SizedBox(height: AppSpacing.xs),
          PrivacyText(
            '$availableLabel available across all cards',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Warns under the home total when some balances have no exchange rate into
/// [targetCurrency] and are therefore left out of it. Tapping opens
/// Currencies, where the missing rate can be added.
class HomeUnconvertedBalanceWarning extends StatelessWidget {
  const HomeUnconvertedBalanceWarning({
    required this.balances,
    required this.targetCurrency,
    required this.locale,
    super.key,
  });

  final List<UnconvertedBalance> balances;
  final String targetCurrency;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final target = targetCurrency.toUpperCase();
    final currencies = {
      for (final item in balances) item.balance.currency.toUpperCase(),
    }.toList();
    final String message;
    if (balances.length == 1) {
      final item = balances.single;
      message =
          'Total leaves out ${formatMoney(item.balance, locale)} in '
          '${item.account.name}. Add a ${currencies.single} → $target rate.';
    } else {
      message =
          'Total leaves out ${balances.length} balances with no rate to '
          '$target (${currencies.join(', ')}). Add the missing rates.';
    }
    return Semantics(
      button: true,
      label: 'Total incomplete. Open currencies to add missing rates.',
      child: InkWell(
        key: const ValueKey('home-unconverted-warning'),
        onTap: () => context.push('/currencies'),
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: scheme.warning.withAlphaFactor(0.12),
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: scheme.warning.withAlphaFactor(0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: scheme.warning,
              ),
              const SizedBox(width: AppSpacing.xxs),
              Expanded(
                child: PrivacyText(
                  message,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
