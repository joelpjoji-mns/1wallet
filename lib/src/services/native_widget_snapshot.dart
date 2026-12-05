import 'dart:math' as math;
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:intl/intl.dart';

import '../data/ledger_models.dart';
import '../ledger/ledger_selectors.dart';
import '../utils/date_range_utils.dart';

enum NativeWidgetAvailability { ready, loading, signedOut, error, private }

/// Versioned, atomic native payload. Money is formatted by the ledger helpers,
/// never recomputed by a launcher or inferred from a missing field.
Map<String, Object?> buildNativeWidgetSnapshot(
  LedgerState state, {
  required DateTime now,
  NativeWidgetAvailability availability = NativeWidgetAvailability.ready,
  Map<String, Object>? appearance,
}) {
  if (state.preferences.privacyModeEnabled) {
    availability = NativeWidgetAvailability.private;
  }
  final snapshot = <String, Object?>{
    'version': 2,
    'updatedAt': now.millisecondsSinceEpoch,
    'availability': availability.name,
    'appearance': ?appearance,
  };
  if (availability != NativeWidgetAvailability.ready) return snapshot;

  final currency = state.preferences.displayCurrency.toUpperCase();
  final locale = state.preferences.locale;
  String money(Money value) => formatMoney(value, locale);
  String amount(int value) =>
      money(Money(amountMinor: value, currency: currency));
  int converted(Money value) {
    final result = convertMoneyForDisplay(state, value, currency);
    if (result.currency.toUpperCase() != currency) {
      throw StateError('Exchange rate unavailable');
    }
    return result.amountMinor;
  }

  Map<String, Object?> row(
    String label,
    String value, {
    String detail = '',
    String? route,
    String tone = 'neutral',
    double? progress,
  }) => {
    'label': label,
    'value': value,
    'detail': detail,
    'route': ?route,
    'tone': tone,
    if (progress != null) 'progress': progress.clamp(0.0, 1.0),
  };
  Map<String, Object?> content(
    String value,
    String summary,
    List<Map<String, Object?>> rows, {
    String status = 'ready',
    String tone = 'neutral',
    List<double>? chart,
  }) => {
    'value': value,
    'summary': summary,
    'rows': rows,
    'status': status,
    'tone': tone,
    'chart': ?chart,
  };
  final widgets = <String, Object?>{};
  snapshot['widgets'] = widgets;
  widgets['quick_actions'] = content('Add a record', 'Capture or review', [
    row('Add expense', '', route: '/add?type=expense'),
    row('Add income', '', route: '/add?type=income'),
    row('Scan receipt', '', route: '/add?scan=1'),
    row('Review inbox', '', route: '/review'),
  ]);
  final pending = state.captureCandidates
      .where((candidate) => candidate.status == 'pending')
      .length;
  widgets['pending_review'] = content(
    '$pending',
    pending == 0 ? 'Everything reviewed' : 'Records to verify',
    [row('Review inbox', '$pending pending', route: '/review')],
  );

  final accounts = sortAccounts(
    state.accounts.where((a) => !a.isArchived && !a.isDeleted && a.showOnHome),
  );
  final balances = accountBalanceMap(state);
  final today = DateTime(now.year, now.month, now.day);
  final month = DateTime(now.year, now.month);
  final monthEnd = DateTime(now.year, now.month + 1);
  final records = sortedTransactions(
    state,
    includeScheduled: false,
  ).where((t) => t.status != 'void' && !t.occurredAt.isAfter(now)).toList();
  final accountById = {for (final a in state.accounts) a.id: a};
  final categories = {for (final c in state.categories) c.id: c};
  String name(TransactionRecord t) => t.name?.isNotEmpty == true
      ? t.name!
      : categories[t.categoryId]?.name ?? 'Transaction';
  String accountRoute(String id) => '/account/${Uri.encodeComponent(id)}';
  String recordRoute(String id) => '/transaction/${Uri.encodeComponent(id)}';

  try {
    // Validate inputs before using selectors that intentionally retain the
    // original currency when a rate is missing.
    for (final a in state.accounts) {
      converted(accountBalanceFromMap(balances, a));
      if (a.creditLimit != null) converted(a.creditLimit!);
    }
    for (final t in records) {
      converted(t.amount);
      if (t.counterAmount != null) converted(t.counterAmount!);
    }
    final balance = totalBalance(state);
    final worth = netWorth(state);
    final flow = flowForPeriod(
      state,
      formatCustomDateRangeKey(
        DateTimeRange(start: month, end: DateTime(now.year, now.month + 1, 0)),
      ),
    );
    final income = flow.income.amountMinor;
    final expense = flow.expense.amountMinor;
    final hasAccounts = state.accounts.isNotEmpty;
    widgets['balance'] = content(
      hasAccounts ? money(balance) : 'No accounts',
      'Available balance',
      [
        row('Net worth', money(worth.total)),
        row('Income', amount(income), detail: 'This month', tone: 'positive'),
        row('Spending', amount(expense), detail: 'This month'),
        for (final cur in availableCurrencies(
          state,
        ).where((c) => c != currency).take(3))
          if (rateBetween(state, currency, cur) case final rate?
              when rate > 0 && rate.isFinite)
            row(cur, money(convertMoneyForDisplay(state, balance, cur))),
        row('Assets', money(worth.assets)),
        row('Liabilities', money(worth.liabilities), tone: 'negative'),
      ],
      status: hasAccounts ? 'ready' : 'empty',
      tone: balance.amountMinor < 0 ? 'negative' : 'neutral',
    );
    widgets['accounts'] = content(
      accounts.isEmpty
          ? 'No accounts'
          : amount(converted(accountBalanceFromMap(balances, accounts.first))),
      accounts.isEmpty
          ? 'No visible accounts'
          : '${accounts.first.name} · ${accounts.length} accounts',
      [
        for (final a in accounts.take(6))
          row(
            a.name,
            amount(converted(accountBalanceFromMap(balances, a))),
            detail: a.type.replaceAll('_', ' '),
            route: accountRoute(a.id),
            tone: balances[a.id]!.amountMinor < 0 ? 'negative' : 'neutral',
          ),
      ],
      status: accounts.isEmpty ? 'empty' : 'ready',
    );
    String recordAmount(TransactionRecord t) =>
        '${incomeTypes.contains(t.type)
            ? '+'
            : expenseTypes.contains(t.type)
            ? '-'
            : ''}${money(t.amount)}';
    widgets['recent'] = content(
      records.isEmpty ? 'No records' : recordAmount(records.first),
      records.isEmpty ? 'Add your first record' : name(records.first),
      [
        for (final t in records.take(6))
          row(
            name(t),
            recordAmount(t),
            detail:
                '${DateFormat.MMMd(locale).format(t.occurredAt)} · ${accountById[t.accountId]?.name ?? ''}',
            route: recordRoute(t.id),
            tone: incomeTypes.contains(t.type)
                ? 'positive'
                : expenseTypes.contains(t.type)
                ? 'negative'
                : 'neutral',
          ),
      ],
      status: records.isEmpty ? 'empty' : 'ready',
      tone: records.isEmpty
          ? 'neutral'
          : incomeTypes.contains(records.first.type)
          ? 'positive'
          : expenseTypes.contains(records.first.type)
          ? 'negative'
          : 'neutral',
    );
    final expenses = records.where(
      (t) =>
          expenseTypes.contains(t.type) &&
          !t.isExcludedFromReports &&
          !isHiddenInterest(state, t),
    );
    final todayExpense = expenses
        .where((t) => !t.occurredAt.isBefore(today))
        .fold(0, (sum, t) => sum + converted(t.amount));
    final remainingDays = DateTime.utc(
      monthEnd.year,
      monthEnd.month,
      monthEnd.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    widgets['safe'] = content(
      income > 0
          ? amount(math.max(0, (income - expense) ~/ remainingDays))
          : 'Not available',
      income > 0
          ? 'Daily estimate · $remainingDays ${remainingDays == 1 ? 'day' : 'days'} left'
          : 'Record income to calculate',
      [
        row('Spent today', amount(todayExpense)),
        row('Income', amount(income), detail: 'This month'),
        row(
          'Spending',
          amount(expense),
          detail: 'This month',
          progress: income > 0 ? expense / income : null,
        ),
      ],
      status: income > 0 ? 'ready' : 'empty',
    );
    final plans =
        scheduledTransactions(
            state,
          ).where((t) => t.status != 'void' && t.status != 'paused').toList()
          ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    var dueExpense = 0;
    var overdue = 0;
    for (final t in plans) {
      if (expenseTypes.contains(t.type)) dueExpense += converted(t.amount);
      if (t.occurredAt.isBefore(today)) overdue++;
    }
    widgets['upcoming'] = content(
      plans.isEmpty ? 'Nothing due' : amount(dueExpense),
      '${plans.length} planned · $overdue overdue',
      [
        for (final t in plans.take(6))
          row(
            name(t),
            money(t.amount),
            detail: t.occurredAt.isBefore(today)
                ? 'Overdue'
                : '${DateFormat.MMMd(locale).format(t.occurredAt)} · ${accountById[t.accountId]?.name ?? ''}',
            route: '/recurring/${Uri.encodeComponent(t.id)}',
            tone: t.occurredAt.isBefore(today) ? 'negative' : 'neutral',
          ),
      ],
      status: plans.isEmpty ? 'empty' : 'ready',
    );
    widgets['calendar'] = content(amount(todayExpense), 'Spent today', [
      row(
        DateFormat.yMMMM(locale).format(month),
        amount(expense),
        route: '/calendar',
      ),
      for (var i = 1; i <= 5; i++)
        row(
          DateFormat.MMMd(locale).format(addCalendarDays(today, -i)),
          amount(
            expenses
                .where(
                  (t) =>
                      !t.occurredAt.isBefore(addCalendarDays(today, -i)) &&
                      t.occurredAt.isBefore(addCalendarDays(today, 1 - i)),
                )
                .fold(0, (sum, t) => sum + converted(t.amount)),
          ),
          route: '/calendar',
        ),
    ]);

    // Reconstruct actual net worth at daily boundaries, including both sides
    // of transfers only when their accounts count in net worth.
    var running = worth.total.amountMinor;
    final points = <int>[running];
    for (var i = 0; i < 30; i++) {
      final end = addCalendarDays(today, -i);
      final start = addCalendarDays(today, -i - 1);
      final intervalEnd = i == 0 ? now : addCalendarDays(end, 1);
      final intervalStart = i == 0 ? end : addCalendarDays(start, 1);
      for (final t in records.where(
        (t) =>
            !t.occurredAt.isBefore(intervalStart) &&
            (t.occurredAt.isBefore(intervalEnd) ||
                (i == 0 && t.occurredAt.isAtSameMomentAs(now))),
      )) {
        if (accountById[t.accountId]?.countsInNetWorth == true) {
          running -= converted(t.amount.copyWith(amountMinor: sourceDelta(t)));
        }
        if (accountById[t.counterAccountId]?.countsInNetWorth == true) {
          running -= converted(
            (t.counterAmount ?? t.amount).copyWith(
              amountMinor: counterDelta(t),
            ),
          );
        }
      }
      points.insert(0, running);
    }
    final min = points.reduce(math.min);
    final range = math.max(1, points.reduce(math.max) - min);
    final delta = worth.total.amountMinor - points.first;
    widgets['balance_trend'] = content(
      money(worth.total),
      'Net worth · last 30 days',
      [
        row('Change', amount(delta), tone: delta < 0 ? 'negative' : 'positive'),
        row('Assets', money(worth.assets)),
        row('Liabilities', money(worth.liabilities)),
      ],
      chart: points.map((p) => (p - min) / range).toList(),
    );

    final totals = <String, int>{};
    for (final t in expenses.where((t) => !t.occurredAt.isBefore(month))) {
      final id = categories.containsKey(t.categoryId) ? t.categoryId! : '';
      totals[id] = (totals[id] ?? 0) + converted(t.amount);
    }
    final sorted = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    widgets['top_categories'] =
        content(amount(expense), 'Spending this month', [
          for (final entry in sorted.take(6))
            row(
              categories[entry.key]?.name ?? 'Uncategorized',
              amount(entry.value),
              progress: expense > 0 ? entry.value / expense : null,
              route: '/categories',
            ),
        ], status: sorted.isEmpty ? 'empty' : 'ready');
    final rates = <Map<String, Object?>>[];
    for (final cur in availableCurrencies(
      state,
    ).where((c) => c != currency).take(6)) {
      final rate = rateBetween(state, currency, cur);
      rates.add(
        row(
          cur,
          rate != null && rate > 0 && rate.isFinite
              ? rate.toStringAsPrecision(6)
              : 'Unavailable',
          detail: '1 $currency',
          route: '/currencies',
        ),
      );
    }
    widgets['currency_values'] = content(
      rates.isEmpty
          ? 'No rates'
          : '${rates.first['value']} ${rates.first['label']}',
      '1 $currency · saved rate',
      rates,
      status: rates.isEmpty ? 'empty' : 'ready',
    );
    final groups = <String, int>{};
    final counts = <String, int>{};
    for (final a in accounts) {
      final group = a.groupName?.isNotEmpty == true ? a.groupName! : 'Other';
      groups[group] =
          (groups[group] ?? 0) + converted(accountBalanceFromMap(balances, a));
      counts[group] = (counts[group] ?? 0) + 1;
    }
    widgets['account_groups'] = content(
      groups.isEmpty ? 'No groups' : amount(groups.values.first),
      groups.isEmpty
          ? 'Accounts by group'
          : '${groups.keys.first} · ${groups.length} groups',
      [
        for (final g in groups.entries.take(6))
          row(
            g.key,
            amount(g.value),
            detail: '${counts[g.key]} accounts',
            route: '/accounts',
          ),
      ],
      status: groups.isEmpty ? 'empty' : 'ready',
    );
    var limit = 0;
    var used = 0;
    var incompleteLimits = false;
    var hasKnownLimit = false;
    for (final a in state.accounts.where(
      (a) =>
          !a.isArchived &&
          !a.isDeleted &&
          (a.type == 'card' || a.type == 'credit_card'),
    )) {
      incompleteLimits = incompleteLimits || a.creditLimit == null;
      hasKnownLimit = hasKnownLimit || a.creditLimit != null;
      limit += a.creditLimit == null ? 0 : converted(a.creditLimit!);
      used += math.max(0, -converted(accountBalanceFromMap(balances, a)));
    }
    widgets['credit_utilization'] = content(
      incompleteLimits && hasKnownLimit
          ? 'Limits incomplete'
          : limit > 0
          ? '${(used * 100 / limit).round()}%'
          : 'No limit set',
      'Credit utilization',
      [
        row(
          'Used',
          amount(used),
          progress: limit > 0 && !incompleteLimits ? used / limit : null,
        ),
        row(
          incompleteLimits && hasKnownLimit
              ? 'Known credit limits'
              : 'Credit limit',
          hasKnownLimit ? amount(limit) : 'Not set',
          route: '/cards',
        ),
      ],
      status: limit > 0 && !incompleteLimits ? 'ready' : 'empty',
      tone: limit > 0 && !incompleteLimits && used * 100 > limit * 80
          ? 'negative'
          : 'neutral',
    );
    final saved = income - expense;
    widgets['savings_rate'] = content(
      income > 0 ? '${(saved * 100 / income).round()}%' : 'Not available',
      'Savings rate · this month',
      [
        row(
          'Net saved',
          amount(saved),
          tone: saved < 0 ? 'negative' : 'positive',
        ),
        row('Income', amount(income)),
        row('Spending', amount(expense)),
      ],
      status: income > 0 ? 'ready' : 'empty',
      tone: saved < 0 ? 'negative' : 'positive',
    );
    final tags = <String, int>{};
    final tagCounts = <String, int>{};
    for (final t in records) {
      for (final tag in t.tags) {
        tags[tag] = (tags[tag] ?? 0) + converted(t.amount);
        tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
      }
    }
    tags.removeWhere((_, total) => total == 0);
    final sortedTags = tags.keys.toList()
      ..sort((a, b) => tagCounts[b]!.compareTo(tagCounts[a]!));
    widgets['tag_cloud'] = content(
      tags.isEmpty ? 'No tags' : amount(tags[sortedTags.first]!),
      tags.isEmpty
          ? 'Tagged records · all time'
          : '${sortedTags.first} · all time',
      [
        for (final tag in sortedTags.take(6))
          row(
            tag,
            amount(tags[tag]!),
            detail: '${tagCounts[tag]} records',
            route: '/?tab=1',
          ),
      ],
      status: tags.isEmpty ? 'empty' : 'ready',
    );
    final liquid = accounts
        .where(
          (a) => const ['cash', 'bank', 'checking', 'savings'].contains(a.type),
        )
        .fold(
          0,
          (sum, a) =>
              sum + math.max(0, converted(accountBalanceFromMap(balances, a))),
        );
    widgets['cash_burn_runway'] = content(
      expense > 0
          ? '${(liquid / expense).toStringAsFixed(1)} mo'
          : 'Not available',
      'Runway · current month spending',
      [
        row('Liquid reserves', amount(liquid)),
        row('Monthly spending', amount(expense)),
      ],
      status: expense > 0 ? 'ready' : 'empty',
    );
    final expenseDates = expenses.map((t) {
      final date = t.occurredAt.toLocal();
      return DateTime(date.year, date.month, date.day);
    }).toSet();
    var streak = 0;
    var best = 0;
    var run = 0;
    // Only count observed days, never invent history before the first record.
    if (records.isNotEmpty) {
      final first = records.last.occurredAt.toLocal();
      for (
        var d = addCalendarDays(today, -1);
        !d.isBefore(DateTime(first.year, first.month, first.day)) &&
            !expenseDates.contains(d);
        d = addCalendarDays(d, -1)
      ) {
        streak++;
      }
      if (expenseDates.contains(today)) streak = 0;
      for (
        var d = addCalendarDays(today, -1);
        !d.isBefore(DateTime(first.year, first.month, first.day));
        d = addCalendarDays(d, -1)
      ) {
        if (expenseDates.contains(d)) {
          run = 0;
        } else {
          run++;
          best = math.max(best, run);
        }
      }
    }
    widgets['no_spend_streak'] =
        content('${math.max(0, streak)} days', 'Completed no-spend days', [
          row('Best recorded streak', '$best days'),
          row('Spent today', amount(todayExpense)),
        ], status: records.isEmpty ? 'empty' : 'ready');
    var weekday = 0;
    var weekend = 0;
    var weekdayDays = 0;
    var weekendDays = 0;
    for (var i = 0; i < 30; i++) {
      final d = addCalendarDays(today, -i);
      if (d.weekday >= DateTime.saturday) {
        weekendDays++;
      } else {
        weekdayDays++;
      }
    }
    for (final t in expenses.where(
      (t) => !t.occurredAt.isBefore(addCalendarDays(today, -29)),
    )) {
      if (t.occurredAt.toLocal().weekday >= DateTime.saturday) {
        weekend += converted(t.amount);
      } else {
        weekday += converted(t.amount);
      }
    }
    final weekdayAvg = weekday ~/ weekdayDays;
    final weekendAvg = weekend ~/ weekendDays;
    widgets['weekend_weekday'] = content(
      weekdayAvg > 0
          ? '${(weekendAvg / weekdayAvg).toStringAsFixed(1)}x'
          : 'Not available',
      'Weekend / weekday · last 30 days',
      [
        row('Weekday average', amount(weekdayAvg)),
        row('Weekend average', amount(weekendAvg)),
      ],
      status: weekdayAvg > 0 ? 'ready' : 'empty',
    );
  } on StateError {
    for (final id in nativeFinancialWidgetIds) {
      widgets[id] = content(
        'Unavailable',
        'Exchange rate needed · open app',
        [],
        status: 'error',
      );
    }
  }
  return snapshot;
}

const nativeFinancialWidgetIds = [
  'balance',
  'accounts',
  'recent',
  'safe',
  'upcoming',
  'calendar',
  'balance_trend',
  'top_categories',
  'currency_values',
  'account_groups',
  'credit_utilization',
  'savings_rate',
  'tag_cloud',
  'cash_burn_runway',
  'no_spend_streak',
  'weekend_weekday',
];
