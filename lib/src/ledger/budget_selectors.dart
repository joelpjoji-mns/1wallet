import 'dart:math' as math;

import '../data/ledger_models.dart';
import 'ledger_selectors.dart';
import 'split_selectors.dart';

/// Spending at or above this share of the available amount is "near limit".
const budgetNearLimitPercent = 80;

/// Record types that count as spending against a budget. Refunds are
/// subtracted; transfers, card payments, loans and investments never count.
const budgetSpendTypes = {'expense', 'fee', 'interest_out'};

/// Rollover is chained over at most this many months.
const _maxRolloverMonths = 120;

enum BudgetHealth { onTrack, nearLimit, over }

/// The first instant of the calendar month containing [date] (local time).
DateTime budgetMonthStart(DateTime date) {
  final local = date.toLocal();
  return DateTime(local.year, local.month);
}

int _monthIndex(DateTime date) {
  final local = date.toLocal();
  return local.year * 12 + local.month - 1;
}

DateTime _monthFromIndex(int index) => DateTime(index ~/ 12, index % 12 + 1);

/// One budget in one month. Amounts are minor units of the budget currency.
class BudgetMonthStatus {
  const BudgetMonthStatus({
    required this.budget,
    required this.month,
    required this.spentMinor,
    required this.carryInMinor,
    required this.missingRate,
  });

  final Budget budget;

  /// First day of the month.
  final DateTime month;

  /// Net spending (expenses minus refunds, never below zero).
  final int spentMinor;

  /// Unspent (positive) or overspent (negative) amount carried from earlier
  /// months; always zero without rollover.
  final int carryInMinor;

  /// Some records could not be converted into the budget currency.
  final bool missingRate;

  int get limitMinor => budget.limitMinor;
  int get availableMinor => limitMinor + carryInMinor;
  int get remainingMinor => availableMinor - spentMinor;

  /// Whole percent of the available amount already spent.
  int get percentUsed {
    if (availableMinor <= 0) {
      return spentMinor > 0 || availableMinor < 0 ? 100 : 0;
    }
    return spentMinor * 100 ~/ availableMinor;
  }

  /// Progress bar fill from 0 to 1 (display only).
  double get progress {
    if (availableMinor <= 0) {
      return spentMinor > 0 || availableMinor < 0 ? 1 : 0;
    }
    return (spentMinor / availableMinor).clamp(0.0, 1.0);
  }

  BudgetHealth get health {
    if (remainingMinor < 0) return BudgetHealth.over;
    if (availableMinor > 0 &&
        spentMinor * 100 >= availableMinor * budgetNearLimitPercent) {
      return BudgetHealth.nearLimit;
    }
    return BudgetHealth.onTrack;
  }
}

class _MonthlySpend {
  final byCategory = <int, Map<String?, int>>{};
  final missingRateMonths = <int>{};
}

final _monthlySpendExpando = Expando<_MonthlySpend>();

/// Net spending per month and category in base-currency minor units. Split
/// records count once per line under the line's category; foreign records
/// use their stored base amount (the rate when they were recorded).
_MonthlySpend _monthlySpend(LedgerState state) {
  final cached = _monthlySpendExpando[state];
  if (cached != null) return cached;
  final result = _MonthlySpend();
  for (final record in state.transactions) {
    if (!isPostedRecord(record) || record.isExcludedFromReports) continue;
    final isSpend = budgetSpendTypes.contains(record.type);
    if (!isSpend && record.type != 'refund') continue;
    if (isHiddenInterest(state, record)) continue;
    final account = accountById(state, record.accountId);
    if (account != null && (account.isDeleted || !account.includeInReports)) {
      continue;
    }
    final month = _monthIndex(record.occurredAt);
    final totals = result.byCategory.putIfAbsent(month, () => {});
    for (final line in reportLinesOf(record)) {
      final base = transactionBaseMinor(state, line);
      if (base == null) {
        result.missingRateMonths.add(month);
        continue;
      }
      final amount = base.abs();
      totals[line.categoryId] =
          (totals[line.categoryId] ?? 0) + (isSpend ? amount : -amount);
    }
  }
  _monthlySpendExpando[state] = result;
  return result;
}

final _categoryScopeExpando = Expando<Map<String, Set<String>>>();

/// [categoryId] and every category below it.
Set<String> budgetCategoryScope(LedgerState state, String categoryId) {
  final cache = _categoryScopeExpando[state] ??= {};
  final cached = cache[categoryId];
  if (cached != null) return cached;
  final children = <String, List<String>>{};
  for (final category in state.categories) {
    final parent = category.parentId;
    if (parent != null) (children[parent] ??= []).add(category.id);
  }
  final scope = <String>{categoryId};
  final stack = [categoryId];
  while (stack.isNotEmpty) {
    for (final child in children[stack.removeLast()] ?? const <String>[]) {
      if (scope.add(child)) stack.add(child);
    }
  }
  return cache[categoryId] = scope;
}

/// Net spending for [budget] in the month with [monthIndex], in the budget
/// currency, plus whether any amount could not be converted.
(int, bool) _spentInMonth(LedgerState state, Budget budget, int monthIndex) {
  final spend = _monthlySpend(state);
  final totals = spend.byCategory[monthIndex] ?? const <String?, int>{};
  var baseTotal = 0;
  if (budget.categoryId == null) {
    for (final value in totals.values) {
      baseTotal += value;
    }
  } else {
    for (final id in budgetCategoryScope(state, budget.categoryId!)) {
      baseTotal += totals[id] ?? 0;
    }
  }
  var missing = spend.missingRateMonths.contains(monthIndex);
  baseTotal = math.max(0, baseTotal);
  final base = state.preferences.baseCurrency.toUpperCase();
  final target = budget.currency.isEmpty ? base : budget.currency;
  if (target.toUpperCase() == base || baseTotal == 0) {
    return (baseTotal, missing);
  }
  final converted = tryConvertMoney(
    state,
    Money(amountMinor: baseTotal, currency: base),
    target,
  );
  if (converted == null) return (0, true);
  return (converted.amountMinor, missing);
}

/// Net spending for [budget] in the month containing [month].
int budgetSpentMinor(LedgerState state, Budget budget, DateTime month) =>
    _spentInMonth(state, budget, _monthIndex(month)).$1;

/// [budget] in the month containing [month], including rollover: each month
/// since the budget was created passes on `limit + carry - spent`, so unspent
/// money adds to next month and overspending reduces it.
BudgetMonthStatus budgetMonthStatus(
  LedgerState state,
  Budget budget,
  DateTime month,
) {
  final target = _monthIndex(month);
  final (spent, missing) = _spentInMonth(state, budget, target);
  var carry = 0;
  if (budget.rollover) {
    final first = math.max(
      _monthIndex(budget.createdAt),
      target - _maxRolloverMonths,
    );
    for (var index = first; index < target; index++) {
      carry += budget.limitMinor - _spentInMonth(state, budget, index).$1;
    }
  }
  return BudgetMonthStatus(
    budget: budget,
    month: _monthFromIndex(target),
    spentMinor: spent,
    carryInMinor: carry,
    missingRate: missing,
  );
}

/// Every budget for the month containing [month]: the overall budget first,
/// then category budgets by category name.
List<BudgetMonthStatus> budgetStatusesForMonth(
  LedgerState state,
  DateTime month,
) {
  final statuses = [
    for (final budget in state.budgets) budgetMonthStatus(state, budget, month),
  ];
  String sortKey(Budget budget) => budget.categoryId == null
      ? ''
      : categoryPath(
          state,
          categoryById(state, budget.categoryId),
        ).toLowerCase();
  statuses.sort((a, b) {
    final byKind = (a.budget.isOverall ? 0 : 1).compareTo(
      b.budget.isOverall ? 0 : 1,
    );
    if (byKind != 0) return byKind;
    return sortKey(a.budget).compareTo(sortKey(b.budget));
  });
  return statuses;
}

/// Display name of [budget]: its category path or "Overall budget".
String budgetLabel(LedgerState state, Budget budget) {
  if (budget.categoryId == null) return 'Overall budget';
  final category = categoryById(state, budget.categoryId);
  return category == null ? 'Deleted category' : categoryPath(state, category);
}
