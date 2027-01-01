import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/budget_selectors.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../common/minor_units_input.dart';
import '../common/route_scaffold.dart';

/// Parses a `YYYY-MM` month key (as used by `/budgets?month=`).
DateTime? parseBudgetMonthKey(String? key) {
  final match = RegExp(r'^(\d{4})-(\d{1,2})$').firstMatch(key?.trim() ?? '');
  if (match == null) return null;
  final month = int.parse(match.group(2)!);
  if (month < 1 || month > 12) return null;
  return DateTime(int.parse(match.group(1)!), month);
}

String budgetMonthLabel(DateTime month, String locale) {
  try {
    return DateFormat.yMMMM(locale.replaceAll('_', '-')).format(month);
  } catch (_) {
    return DateFormat.yMMMM().format(month);
  }
}

MetricTone budgetHealthTone(BudgetHealth health) => switch (health) {
  BudgetHealth.over => MetricTone.danger,
  BudgetHealth.nearLimit => MetricTone.warning,
  BudgetHealth.onTrack => MetricTone.positive,
};

/// Monthly budgets with spending so far, one calendar month at a time.
class BudgetsScreen extends ConsumerStatefulWidget {
  const BudgetsScreen({super.key, this.initialMonth});

  final DateTime? initialMonth;

  @override
  ConsumerState<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends ConsumerState<BudgetsScreen> {
  late DateTime _month = budgetMonthStart(
    widget.initialMonth ?? DateTime.now(),
  );

  void _shift(int months) =>
      setState(() => _month = DateTime(_month.year, _month.month + months));

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final statuses = budgetStatusesForMonth(state, _month);
    final overall = statuses.where((s) => s.budget.isOverall).toList();
    final categories = statuses.where((s) => !s.budget.isOverall).toList();
    final currentMonth = budgetMonthStart(DateTime.now());
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return RouteScaffold(
      title: 'Budgets',
      actions: [
        HeaderIconButton(
          key: const ValueKey('budget-new'),
          icon: Icons.add_rounded,
          tooltip: 'New budget',
          semanticLabel: 'New budget',
          onPressed: () => context.push('/budgets/new'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MonthSwitcher(
            label: budgetMonthLabel(_month, state.preferences.locale),
            showToday: _month != currentMonth,
            onPrevious: () => _shift(-1),
            onNext: () => _shift(1),
            onToday: () => setState(() => _month = currentMonth),
          ),
          const SizedBox(height: AppSpacing.md),
          if (statuses.isEmpty)
            EmptyState(
              key: const ValueKey('budgets-empty'),
              icon: Icons.pie_chart_outline_rounded,
              title: 'No budgets yet',
              body:
                  'Set a monthly limit for a category, or one for all '
                  'spending, and see how much is left as you go.',
              actionLabel: 'Create budget',
              actionIcon: Icons.add_rounded,
              onAction: () => context.push('/budgets/new'),
            )
          else ...[
            _BudgetSummary(statuses: statuses),
            const SizedBox(height: AppSpacing.md),
            if (overall.isNotEmpty) ...[
              AppGroupedSection(
                header: 'All spending',
                children: [_BudgetTile(state: state, status: overall.first)],
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (categories.isNotEmpty) ...[
              AppGroupedSection(
                header: 'Categories',
                children: [
                  for (final (index, status) in categories.indexed) ...[
                    if (index > 0) const GlassDivider(),
                    _BudgetTile(state: state, status: status),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            Text(
              'Budgets follow calendar months in '
              '${state.preferences.baseCurrency}. Split records count in '
              'each line\'s category, subcategories count towards their '
              'parent, and foreign amounts use the rate saved with the '
              'record.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MonthSwitcher extends StatelessWidget {
  const _MonthSwitcher({
    required this.label,
    required this.showToday,
    required this.onPrevious,
    required this.onNext,
    required this.onToday,
  });

  final String label;
  final bool showToday;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              HeaderIconButton(
                key: const ValueKey('budget-month-previous'),
                icon: Icons.chevron_left_rounded,
                tooltip: 'Previous month',
                semanticLabel: 'Previous month',
                onPressed: onPrevious,
              ),
              Expanded(
                child: Text(
                  label,
                  key: const ValueKey('budget-month-label'),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              HeaderIconButton(
                key: const ValueKey('budget-month-next'),
                icon: Icons.chevron_right_rounded,
                tooltip: 'Next month',
                semanticLabel: 'Next month',
                onPressed: onNext,
              ),
            ],
          ),
          if (showToday)
            Center(
              child: TextButton(
                key: const ValueKey('budget-month-today'),
                style: AppButtonStyles.compact(context),
                onPressed: onToday,
                child: AppButtonLabel(
                  icon: Icons.today_rounded,
                  label: 'This month',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BudgetSummary extends StatelessWidget {
  const _BudgetSummary({required this.statuses});

  final List<BudgetMonthStatus> statuses;

  @override
  Widget build(BuildContext context) {
    int count(BudgetHealth health) =>
        statuses.where((status) => status.health == health).length;
    final tiles = <Widget>[
      MetricTile(
        label: 'On track',
        value: '${count(BudgetHealth.onTrack)}',
        icon: Icons.check_circle_outline_rounded,
        tone: MetricTone.positive,
        compact: true,
      ),
      MetricTile(
        label: 'Near limit',
        value: '${count(BudgetHealth.nearLimit)}',
        icon: Icons.warning_amber_rounded,
        tone: MetricTone.warning,
        compact: true,
      ),
      MetricTile(
        label: 'Over',
        value: '${count(BudgetHealth.over)}',
        icon: Icons.error_outline_rounded,
        tone: MetricTone.danger,
        compact: true,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 384) {
          return AppMetricRow(children: tiles);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppMetricRow(children: tiles.take(2).toList()),
            const SizedBox(height: AppSpacing.sm),
            AppMetricRow(children: tiles.skip(2).toList()),
          ],
        );
      },
    );
  }
}

class _BudgetTile extends StatelessWidget {
  const _BudgetTile({required this.state, required this.status});

  final LedgerState state;
  final BudgetMonthStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final budget = status.budget;
    final category = categoryById(state, budget.categoryId);
    final toneColor = budgetHealthTone(status.health).resolve(scheme);
    String money(int minor) => formatMinorUnits(state, minor, budget.currency);
    final remaining = status.remainingMinor;
    final healthText = switch (status.health) {
      BudgetHealth.over => 'Over by ${money(-remaining)}',
      BudgetHealth.nearLimit => '${money(remaining)} left · near limit',
      BudgetHealth.onTrack => '${money(remaining)} left',
    };
    final carry = status.carryInMinor;
    return AppGroupedTile(
      key: ValueKey('budget-tile-${budget.id}'),
      leading: IconBubble(
        icon: budget.isOverall
            ? Icons.account_balance_wallet_outlined
            : category == null
            ? Icons.category_outlined
            : categoryIcon(category),
        color: category?.color ?? scheme.primary,
        compact: true,
      ),
      title: Text(
        budgetLabel(state, budget),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: AppSpacing.xxs),
          BudgetProgressBar(status: status),
          const SizedBox(height: AppSpacing.xxs),
          MaskedAmountText(
            '${money(status.spentMinor)} of ${money(status.availableMinor)} '
            '· ${status.percentUsed}%',
          ),
          MaskedAmountText(
            healthText,
            key: ValueKey('budget-health-${budget.id}'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: toneColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (budget.rollover && carry != 0)
            MaskedAmountText(
              carry > 0
                  ? 'Includes ${money(carry)} rolled over'
                  : '${money(-carry)} overspent earlier is taken off',
            ),
          if (status.missingRate)
            Text(
              'Some records have no exchange rate yet',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
        ],
      ),
      showChevron: true,
      onTap: () => context.push('/budgets/${budget.id}'),
    );
  }
}

/// Spent share of a budget, coloured by its health.
class BudgetProgressBar extends StatelessWidget {
  const BudgetProgressBar({super.key, required this.status});

  final BudgetMonthStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GlassProgressIndicator.linear(
      value: status.progress,
      color: budgetHealthTone(status.health).resolve(scheme),
      backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
      semanticLabel: '${status.percentUsed}% of budget used',
    );
  }
}
