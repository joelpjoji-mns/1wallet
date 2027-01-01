import 'dart:math' as math;

import '../data/ledger_models.dart';
import 'ledger_selectors.dart';

/// Account types that hold savings and can back a goal.
const goalAccountTypes = {'bank', 'cash', 'wallet', 'savings', 'investment'};

/// Accounts a goal can be linked to.
List<Account> goalLinkableAccounts(LedgerState state) => sortAccounts(
  state.accounts.where(
    (a) => !a.isDeleted && !a.isArchived && goalAccountTypes.contains(a.type),
  ),
);

/// Progress of a goal. Amounts are minor units of the goal currency.
class GoalProgress {
  const GoalProgress({
    required this.goal,
    required this.savedMinor,
    required this.account,
    required this.missingRate,
    required this.monthsLeft,
  });

  final Goal goal;

  /// The linked account balance, or the sum of contributions.
  final int savedMinor;

  /// The linked account when it still exists.
  final Account? account;

  /// The linked account balance could not be converted to the goal currency.
  final bool missingRate;

  /// Calendar months left to save, counting this month and the target month;
  /// `0` once the target date has passed, `null` without a target date.
  final int? monthsLeft;

  bool get isLinked => goal.linkedAccountId != null;
  bool get isLinkMissing => isLinked && account == null;
  int get targetMinor => goal.targetMinor;
  int get remainingMinor => math.max(0, targetMinor - savedMinor);
  bool get isComplete => targetMinor > 0 && savedMinor >= targetMinor;

  /// Whole percent saved, between 0 and 100.
  int get percent {
    if (targetMinor <= 0 || savedMinor <= 0) return 0;
    return math.min(100, savedMinor * 100 ~/ targetMinor);
  }

  /// Progress bar fill from 0 to 1 (display only).
  double get progress => percent / 100;

  /// Amount to save each month to reach the target by the target date,
  /// rounded up to a whole minor unit; the full remainder once overdue.
  int? get requiredPerMonthMinor {
    final months = monthsLeft;
    if (months == null || remainingMinor == 0) return null;
    if (months <= 0) return remainingMinor;
    return (remainingMinor + months - 1) ~/ months;
  }

  bool get isOverdue =>
      !goal.isAchieved && !isComplete && monthsLeft != null && monthsLeft == 0;
}

/// Months from the month of [today] through the month of [target] inclusive,
/// or `0` when [target] is before [today].
int goalMonthsLeft(DateTime today, DateTime target) {
  final day = DateTime(today.year, today.month, today.day);
  final end = DateTime(target.year, target.month, target.day);
  if (end.isBefore(day)) return 0;
  return (end.year - day.year) * 12 + end.month - day.month + 1;
}

GoalProgress goalProgress(LedgerState state, Goal goal, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final monthsLeft = goal.targetDate == null
      ? null
      : goalMonthsLeft(today, goal.targetDate!);
  if (goal.linkedAccountId != null) {
    final account = accountById(state, goal.linkedAccountId);
    if (account == null || account.isDeleted) {
      return GoalProgress(
        goal: goal,
        savedMinor: 0,
        account: null,
        missingRate: false,
        monthsLeft: monthsLeft,
      );
    }
    final converted = tryConvertMoney(
      state,
      accountBalance(state, account),
      goal.currency,
    );
    return GoalProgress(
      goal: goal,
      savedMinor: converted?.amountMinor ?? 0,
      account: account,
      missingRate: converted == null,
      monthsLeft: monthsLeft,
    );
  }
  return GoalProgress(
    goal: goal,
    savedMinor: goal.contributions.fold(0, (sum, c) => sum + c.amountMinor),
    account: null,
    missingRate: false,
    monthsLeft: monthsLeft,
  );
}

/// Goals in progress first (nearest target date first), then achieved ones.
List<GoalProgress> goalProgressList(LedgerState state, {DateTime? now}) {
  final items = [
    for (final goal in state.goals) goalProgress(state, goal, now: now),
  ];
  items.sort((a, b) {
    final done = (a.goal.isAchieved ? 1 : 0).compareTo(
      b.goal.isAchieved ? 1 : 0,
    );
    if (done != 0) return done;
    final aDate = a.goal.targetDate;
    final bDate = b.goal.targetDate;
    if (aDate != null && bDate != null && aDate != bDate) {
      return aDate.compareTo(bDate);
    }
    if (aDate != null && bDate == null) return -1;
    if (aDate == null && bDate != null) return 1;
    return a.goal.name.toLowerCase().compareTo(b.goal.name.toLowerCase());
  });
  return items;
}
