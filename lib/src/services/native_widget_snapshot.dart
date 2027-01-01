import 'dart:math' as math;

import 'package:flutter/material.dart' show DateTimeRange;
import 'package:intl/intl.dart';

import '../data/ledger_models.dart';
import '../ledger/ledger_selectors.dart';
import '../ledger/split_selectors.dart';
import '../utils/date_range_utils.dart';

enum NativeWidgetAvailability { ready, loading, signedOut, error, private }

/// Formats an FX rate with [significantDigits] significant digits in plain
/// decimal notation (never exponent) without trailing zeros.
String formatWidgetRate(double rate, {int significantDigits = 6}) {
  if (!rate.isFinite || rate == 0) return rate.toString();
  final magnitude = (math.log(rate.abs()) / math.ln10).floor();
  final decimals = (significantDigits - 1 - magnitude).clamp(0, 20);
  var text = rate.toStringAsFixed(decimals);
  if (text.contains('.')) {
    text = text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  return text;
}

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
    int? color,
  }) => {
    'label': label,
    'value': value,
    'detail': detail,
    'route': ?route,
    'tone': tone,
    if (progress != null) 'progress': progress.clamp(0.0, 1.0),
    'color': ?color,
  };
  Map<String, Object?> content(
    String value,
    String summary,
    List<Map<String, Object?>> rows, {
    String status = 'ready',
    String tone = 'neutral',
    List<double>? chart,
    String? period,
    String? badge,
    String? kicker,
    String? subtitle,
    Map<String, Object?>? progressMeta,
    Map<String, Object?>? chartMeta,
    List<Map<String, Object?>>? bars,
    String? barsMaxLabel,
    double? splitPct,
    List<Map<String, Object?>>? pair,
    List<String>? chips,
    List<Map<String, Object?>>? days,
    double? progress,
  }) => {
    'value': value,
    'summary': summary,
    'rows': rows,
    'status': status,
    'tone': tone,
    'chart': ?chart,
    'period': ?period,
    'badge': ?badge,
    'kicker': ?kicker,
    'subtitle': ?subtitle,
    'progressMeta': ?progressMeta,
    'chartMeta': ?chartMeta,
    'bars': ?bars,
    'barsMaxLabel': ?barsMaxLabel,
    if (splitPct != null) 'splitPct': splitPct.clamp(0.0, 1.0),
    'pair': ?pair,
    'chips': ?chips,
    'days': ?days,
    if (progress != null) 'progress': progress.clamp(0.0, 1.0),
  };
  final widgets = <String, Object?>{};
  snapshot['widgets'] = widgets;
  widgets['quick_actions'] = content('Add a record', 'Capture or review', [
    row('Add expense', '', route: '/add?type=expense'),
    row('Add income', '', route: '/add?type=income'),
    row('Scan receipt', '', route: '/add?scan=1'),
    row('Review inbox', '', route: '/review'),
  ], period: 'Shortcuts');
  final pendingItems = state.captureCandidates
      .where((candidate) => candidate.status == 'pending')
      .toList();
  final pending = pendingItems.length;
  widgets['pending_review'] = content(
    '$pending',
    pending == 0
        ? 'No incoming alerts to verify'
        : '$pending incoming transaction${pending > 1 ? 's' : ''} to confirm',
    pendingItems.isEmpty
        ? [row('Review inbox', '0 pending', route: '/review')]
        : [
            for (final c in pendingItems.take(4))
              row(
                c.merchant?.isNotEmpty == true
                    ? c.merchant!
                    : (c.rawText != null && c.rawText!.length > 30
                          ? '${c.rawText!.substring(0, 30)}...'
                          : (c.rawText ?? 'Transaction alert')),
                c.parsedAmount != null ? money(c.parsedAmount!) : 'Review',
                detail: c.suggestedAccountId != null
                    ? 'Suggested account'
                    : 'Source: ${c.source.toUpperCase()}',
                route: '/review',
                tone: c.parsedAmount != null ? 'negative' : 'neutral',
              ),
          ],
    period: 'Inbox',
    kicker: 'Needs review',
    subtitle: pending == 0
        ? 'No incoming alerts to verify'
        : '$pending incoming transaction${pending > 1 ? 's' : ''} to confirm',
    badge: pending == 0 ? 'All caught up' : '$pending new',
    tone: pending > 0 ? 'negative' : 'positive',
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
    int tryConvertedMinor(Money money) {
      final result = tryConvertMoney(state, money, currency);
      return result?.amountMinor ?? 0;
    }

    var missingFxCount = 0;
    for (final a in state.accounts) {
      if (a.isDeleted || a.isArchived) continue;
      if (tryConvertMoney(
            state,
            accountBalanceFromMap(balances, a),
            currency,
          ) ==
          null) {
        missingFxCount++;
      }
    }
    if (missingFxCount > 0) {
      throw StateError('Exchange rate unavailable');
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
    final currencyChips = <String>[
      for (final cur in availableCurrencies(
        state,
      ).where((c) => c != currency).take(3))
        if (rateBetween(state, currency, cur) case final rate?
            when rate > 0 && rate.isFinite)
          '$cur ${money(convertMoneyForDisplay(state, balance, cur))}',
    ];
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
      period: 'This month',
      kicker: 'Available balance',
      subtitle: hasAccounts
          ? 'Net worth ${money(worth.total)}'
          : 'Add an account',
      pair: hasAccounts
          ? [
              {'label': 'Income', 'value': amount(income), 'tone': 'positive'},
              {
                'label': 'Expense',
                'value': amount(expense),
                'tone': 'negative',
              },
            ]
          : null,
      chips: currencyChips.isEmpty ? null : currencyChips,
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
            detail: a.currency.toUpperCase() != currency
                ? '${a.currency.toUpperCase()} · ${accountTypeLabel(a.type)}'
                : accountTypeLabel(a.type),
            route: accountRoute(a.id),
            tone: balances[a.id]!.amountMinor < 0 ? 'negative' : 'neutral',
            color: a.color?.toARGB32(),
          ),
      ],
      status: accounts.isEmpty ? 'empty' : 'ready',
      kicker: accounts.isEmpty ? null : accounts.first.name,
      subtitle: accounts.isEmpty
          ? 'No visible accounts'
          : '${accounts.length} active ${accounts.length == 1 ? 'account' : 'accounts'}',
      period: accounts.isEmpty ? null : '${accounts.length} active',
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
            color: categories[t.categoryId]?.color?.toARGB32(),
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
      period: 'Latest',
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
    final safeDaily = income > 0
        ? math.max(0, (income - expense) ~/ remainingDays)
        : 0;
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final safeRatio = safeDaily > 0
        ? (todayExpense / safeDaily).clamp(0.0, 1.0)
        : (income > 0 && todayExpense > 0 ? 1.0 : 0.0);
    widgets['safe'] = content(
      income > 0 ? amount(safeDaily) : 'Not available',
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
      kicker: income > 0 ? "Today's allowance" : null,
      subtitle: income > 0
          ? '$remainingDays ${remainingDays == 1 ? 'day' : 'days'} remaining in this month'
          : 'Record income to calculate',
      period: 'Day ${now.day}/$daysInMonth',
      badge: income > 0 ? '${(safeRatio * 100).round()}% used' : null,
      progress: income > 0 ? safeRatio : null,
      progressMeta: income > 0
          ? {
              'left': 'Spent today: ${amount(todayExpense)}',
              'right': '${(safeRatio * 100).round()}% used',
              'tone': safeRatio > 0.9 ? 'negative' : 'positive',
            }
          : null,
      tone: income > 0 && safeRatio > 0.9 ? 'negative' : 'neutral',
    );
    final plans =
        scheduledTransactions(state)
            .where((t) => t.status != 'void' && t.status != 'paused')
            .toList()
          ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    var dueExpense = 0;
    var overdue = 0;
    var dueToday = 0;
    for (final t in plans) {
      if (expenseTypes.contains(t.type)) dueExpense += converted(t.amount);
      final day = DateTime(
        t.occurredAt.year,
        t.occurredAt.month,
        t.occurredAt.day,
      );
      if (day.isBefore(today)) {
        overdue++;
      } else if (day.isAtSameMomentAs(today)) {
        dueToday++;
      }
    }
    widgets['upcoming'] = content(
      plans.isEmpty ? 'Nothing due' : amount(dueExpense),
      overdue > 0
          ? '$overdue overdue · $dueToday due today'
          : dueToday > 0
          ? '$dueToday payment${dueToday > 1 ? 's' : ''} due today'
          : '${plans.length} planned · $overdue overdue',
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
            color: categories[t.categoryId]?.color?.toARGB32(),
          ),
      ],
      status: plans.isEmpty ? 'empty' : 'ready',
      kicker: plans.isEmpty ? null : 'Total due',
      subtitle: overdue > 0
          ? '$overdue overdue · $dueToday due today'
          : dueToday > 0
          ? '$dueToday payment${dueToday > 1 ? 's' : ''} due today'
          : 'Scheduled payments & bills',
      period: 'Upcoming',
      badge: overdue > 0
          ? '$overdue overdue'
          : (plans.isNotEmpty ? '${plans.length} due' : null),
      tone: overdue > 0 ? 'negative' : 'neutral',
      pair: [
        {
          'label': 'Due soon',
          'value': '${plans.length}',
          'tone': overdue > 0
              ? 'negative'
              : (plans.isEmpty ? 'neutral' : 'positive'),
        },
        {
          'label': 'Amount',
          'value': amount(dueExpense),
          'tone': overdue > 0 ? 'negative' : 'neutral',
        },
      ],
    );
    final dailyBars = <Map<String, Object?>>[];
    final dailyTotals = <int>[];
    for (var i = 6; i >= 0; i--) {
      final d = addCalendarDays(today, -i);
      final daySpend = expenses
          .where(
            (t) =>
                !t.occurredAt.isBefore(d) &&
                t.occurredAt.isBefore(addCalendarDays(d, 1)),
          )
          .fold(0, (sum, t) => sum + converted(t.amount));
      dailyTotals.add(daySpend);
    }
    final maxDaily = dailyTotals.reduce(math.max);
    final niceBarMax = maxDaily <= 0
        ? 1
        : () {
            final mag = math
                .pow(10, (math.log(maxDaily) / math.ln10).floor())
                .toDouble();
            final norm = maxDaily / mag;
            final step = norm <= 1.5
                ? 1.5
                : norm <= 2.5
                ? 2.5
                : norm <= 5
                ? 5.0
                : 10.0;
            return (step * mag).round();
          }();
    final axisDivisor = math.pow(10, minorUnits(currency));
    String compactAxis(num minorVal) {
      if (minorVal == 0) return '0';
      final absVal = (minorVal / axisDivisor).abs();
      final sign = minorVal < 0 ? '-' : '';
      if (absVal >= 1000000) {
        final m = absVal / 1000000;
        return '$sign${m >= 10 ? m.round() : m.toStringAsFixed(1)}M';
      }
      if (absVal >= 1000) {
        final k = absVal / 1000;
        return '$sign${k >= 10 ? k.round() : k.toStringAsFixed(1)}K';
      }
      return '$sign${absVal.round()}';
    }

    for (var idx = 0; idx < 7; idx++) {
      final d = addCalendarDays(today, idx - 6);
      final spend = dailyTotals[idx];
      final weekday = DateFormat('E', locale).format(d);
      dailyBars.add({
        'label': weekday.isEmpty
            ? ''
            : String.fromCharCode(weekday.runes.first),
        'ratio': maxDaily > 0 ? spend / niceBarMax : 0.0,
        'today': idx == 6,
      });
    }
    widgets['calendar'] = content(
      amount(todayExpense),
      'Spent today',
      [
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
      ],
      kicker: 'Spent today',
      subtitle:
          '${DateFormat.yMMMM(locale).format(month)} · ${amount(expense)}',
      period: DateFormat.MMMM(locale).format(month),
      bars: dailyBars,
      barsMaxLabel: maxDaily > 0 ? compactAxis(niceBarMax) : null,
    );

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
          running -= tryConvertedMinor(
            t.amount.copyWith(amountMinor: sourceDelta(t)),
          );
        }
        if (accountById[t.counterAccountId]?.countsInNetWorth == true) {
          running -= tryConvertedMinor(
            (t.counterAmount ?? t.amount).copyWith(
              amountMinor: counterDelta(t),
            ),
          );
        }
      }
      points.insert(0, running);
    }
    final min = points.reduce(math.min);
    final max = points.reduce(math.max);
    final range = math.max(1, max - min);
    final delta = worth.total.amountMinor - points.first;
    // Build nice Y-axis scale mirroring BalanceTrendHomeWidget in home_widgets.dart.
    var niceMin = min.toDouble();
    var niceMax = max.toDouble();
    if (niceMax == niceMin) {
      niceMax += 100000;
      niceMin -= 100000;
    }
    final rawSpan = niceMax - niceMin;
    var niceInterval = 1.0;
    if (rawSpan > 0) {
      final roughStep = rawSpan / 3;
      final mag = math
          .pow(
            10,
            (math.log(roughStep > 0 ? roughStep : 1) / math.ln10).floor(),
          )
          .toDouble();
      final norm = roughStep / mag;
      final step = norm < 1.5
          ? 1.0
          : norm < 3.5
          ? 2.0
          : norm < 7.5
          ? 5.0
          : 10.0;
      niceInterval = step * mag;
    }
    niceMin = (niceMin / niceInterval).floor() * niceInterval;
    niceMax = (niceMax / niceInterval).ceil() * niceInterval;
    if (niceMin == niceMax) {
      niceMin -= niceInterval;
      niceMax += niceInterval;
    }
    final niceSpan = niceMax - niceMin;
    final yTicks = <Map<String, Object?>>[];
    for (
      var v = niceMin;
      v <= niceMax + niceInterval * 0.01;
      v += niceInterval
    ) {
      yTicks.add({
        'label': compactAxis(v),
        'pos': ((v - niceMin) / niceSpan).clamp(0.0, 1.0),
      });
    }
    // Keep at most 4 evenly distributed Y ticks so gridlines stay uniformly spaced.
    final compactYTicks = yTicks.length <= 4
        ? yTicks
        : yTicks.length == 5
        ? [yTicks[0], yTicks[2], yTicks[4]]
        : [
            yTicks.first,
            yTicks[(yTicks.length - 1) ~/ 3],
            yTicks[((yTicks.length - 1) * 2) ~/ 3],
            yTicks.last,
          ];
    final startDate = addCalendarDays(today, -(points.length - 1));
    final xIndices = <int>{
      0,
      10,
      20,
      points.length - 1,
    }.where((i) => i >= 0 && i < points.length).toList()..sort();
    final xTicks = [
      for (final i in xIndices)
        {
          'label': i == points.length - 1
              ? 'Now'
              : DateFormat(
                  'd MMM',
                  locale,
                ).format(addCalendarDays(startDate, i)),
          'pos': points.length <= 1 ? 0.0 : i / (points.length - 1),
          'today': i == points.length - 1,
        },
    ];
    final trendRangeLabel =
        '${DateFormat('d MMM', locale).format(startDate)} · ${DateFormat('d MMM', locale).format(today)}';
    widgets['balance_trend'] = content(
      money(worth.total),
      'Net worth · last 30 days',
      [
        row('Change', amount(delta), tone: delta < 0 ? 'negative' : 'positive'),
        row('Assets', money(worth.assets)),
        row('Liabilities', money(worth.liabilities)),
        row('30d high', amount(max), tone: max < 0 ? 'negative' : 'positive'),
        row('30d low', amount(min), tone: min < 0 ? 'negative' : 'neutral'),
      ],
      chart: points.map((p) => (p - min) / range).toList(),
      chartMeta: {
        'points': points
            .map((p) => ((p - niceMin) / niceSpan).clamp(0.0, 1.0))
            .toList(),
        'yTicks': compactYTicks,
        'xTicks': xTicks,
        if (niceMin < 0 && niceMax > 0)
          'zeroPos': ((0 - niceMin) / niceSpan).clamp(0.0, 1.0),
      },
      kicker: 'Net worth',
      subtitle: trendRangeLabel,
      period: '30 days',
      badge: delta == 0 ? null : '${delta > 0 ? '+' : ''}${amount(delta)}',
      tone: delta < 0
          ? 'negative'
          : delta > 0
          ? 'positive'
          : 'neutral',
    );

    // Match Flutter's TopCategoriesHomeWidget: signed net amounts
    // (income - expense) rolled up to root categories, sorted by abs().
    final totals = <String, int>{};
    final catColors = <String, int?>{};
    final catNames = <String, String>{};
    for (final t in expandSplitRecords(records).where(
      (t) =>
          !t.occurredAt.isBefore(month) &&
          !t.isExcludedFromReports &&
          !isHiddenInterest(state, t),
    )) {
      final isIncome = incomeTypes.contains(t.type);
      final isExpense = expenseTypes.contains(t.type);
      if (!isIncome && !isExpense) continue;
      final recorded = recordedTransactionValue(state, t, t.amount, currency);
      if (recorded == null) throw StateError('Exchange rate unavailable');
      final signed = isIncome ? recorded.amountMinor : -recorded.amountMinor;
      final category = categories[t.categoryId];
      if (category == null) {
        totals['__uncategorized__'] =
            (totals['__uncategorized__'] ?? 0) + signed;
        catNames['__uncategorized__'] = 'Uncategorized';
      } else {
        final root = rootCategoryFor(state, category);
        totals[root.id] = (totals[root.id] ?? 0) + signed;
        catNames[root.id] = root.name;
        catColors[root.id] = root.color?.toARGB32();
      }
    }
    final sorted = totals.entries.toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    final totalCategoryAbs = sorted.fold<int>(
      0,
      (sum, entry) => sum + entry.value.abs(),
    );
    final netCategoriesTotal = sorted.fold<int>(
      0,
      (sum, entry) => sum + entry.value,
    );
    String signedAmount(int value) =>
        value > 0 ? '+${amount(value)}' : amount(value);
    widgets['top_categories'] = content(
      sorted.isEmpty ? amount(0) : signedAmount(netCategoriesTotal),
      'Net this month',
      [
        for (final entry in sorted.take(6))
          row(
            catNames[entry.key] ?? 'Uncategorized',
            signedAmount(entry.value),
            detail: totalCategoryAbs > 0
                ? '${(entry.value.abs() * 100 / totalCategoryAbs).round()}% share'
                : '',
            progress: totalCategoryAbs > 0
                ? entry.value.abs() / totalCategoryAbs
                : null,
            route: '/categories',
            tone: entry.value > 0
                ? 'positive'
                : entry.value < 0
                ? 'negative'
                : 'neutral',
            color: catColors[entry.key],
          ),
      ],
      status: sorted.isEmpty ? 'empty' : 'ready',
      kicker: 'Net this month',
      subtitle: sorted.isEmpty
          ? 'No category activity'
          : '${sorted.length} active ${sorted.length == 1 ? 'category' : 'categories'}',
      tone: netCategoriesTotal > 0
          ? 'positive'
          : netCategoriesTotal < 0
          ? 'negative'
          : 'neutral',
      period: 'This month',
    );
    final rates = <Map<String, Object?>>[];
    for (final cur in availableCurrencies(
      state,
    ).where((c) => c != currency).take(6)) {
      final rate = rateBetween(state, currency, cur);
      rates.add(
        row(
          cur,
          rate != null && rate > 0 && rate.isFinite
              ? formatWidgetRate(rate)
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
      period: 'Saved rates',
    );
    // Mirror Flutter's AccountGroupsHomeWidget: group all non-archived
    // accounts by account.type (accountTypeLabel), sorted descending by abs().
    final groups = <String, int>{};
    final counts = <String, int>{};
    final allActiveAccounts = state.accounts.where(
      (a) => !a.isArchived && !a.isDeleted,
    );
    for (final a in allActiveAccounts) {
      final group = accountTypeLabel(a.type);
      groups[group] =
          (groups[group] ?? 0) + converted(accountBalanceFromMap(balances, a));
      counts[group] = (counts[group] ?? 0) + 1;
    }
    final sortedGroups = groups.entries.toList()
      ..sort((a, b) {
        final cmp = b.value.abs().compareTo(a.value.abs());
        return cmp == 0 ? a.key.compareTo(b.key) : cmp;
      });
    final maxGroupAbs = sortedGroups.isEmpty
        ? 0
        : sortedGroups.first.value.abs();
    final totalGroupedAccounts = counts.values.fold<int>(0, (s, c) => s + c);
    widgets['account_groups'] = content(
      sortedGroups.isEmpty ? 'No groups' : amount(sortedGroups.first.value),
      sortedGroups.isEmpty
          ? 'Accounts by type'
          : '$totalGroupedAccounts ${totalGroupedAccounts == 1 ? 'account' : 'accounts'} in ${sortedGroups.length} ${sortedGroups.length == 1 ? 'group' : 'groups'}',
      [
        for (final g in sortedGroups.take(6))
          row(
            g.key,
            amount(g.value),
            detail: counts[g.key] == 1
                ? '1 account'
                : '${counts[g.key]} accounts',
            route: '/accounts',
            tone: g.value < 0 ? 'negative' : 'positive',
            progress: maxGroupAbs > 0 ? g.value.abs() / maxGroupAbs : null,
          ),
      ],
      status: sortedGroups.isEmpty ? 'empty' : 'ready',
      kicker: sortedGroups.isEmpty ? null : sortedGroups.first.key,
      subtitle: sortedGroups.isEmpty
          ? 'Accounts by type'
          : '$totalGroupedAccounts ${totalGroupedAccounts == 1 ? 'account' : 'accounts'} in ${sortedGroups.length} ${sortedGroups.length == 1 ? 'group' : 'groups'}',
      period: sortedGroups.isEmpty
          ? null
          : '${sortedGroups.length} ${sortedGroups.length == 1 ? 'group' : 'groups'}',
    );
    var limit = 0;
    var used = 0;
    var incompleteLimits = false;
    var hasKnownLimit = false;
    final cardAccounts = state.accounts
        .where(
          (a) =>
              !a.isArchived &&
              !a.isDeleted &&
              (a.type == 'card' || a.type == 'credit_card'),
        )
        .toList();
    final cardRows = <Map<String, Object?>>[];
    for (final a in cardAccounts) {
      incompleteLimits = incompleteLimits || a.creditLimit == null;
      hasKnownLimit = hasKnownLimit || a.creditLimit != null;
      final cardLimit = a.creditLimit == null ? 0 : converted(a.creditLimit!);
      final cardUsed = math.max(
        0,
        -converted(accountBalanceFromMap(balances, a)),
      );
      limit += cardLimit;
      used += cardUsed;
      if (cardUsed > 0 && cardLimit > 0) {
        final util = cardUsed / cardLimit;
        cardRows.add(
          row(
            a.name,
            '${(util * 100).round()}%',
            detail: '${amount(cardUsed)} of ${amount(cardLimit)}',
            route: '/cards',
            tone: util >= 0.7
                ? 'negative'
                : (util >= 0.3 ? 'neutral' : 'positive'),
            progress: util,
            color: a.color?.toARGB32(),
          ),
        );
      }
    }
    cardRows.sort(
      (a, b) => ((b['progress'] as double?) ?? 0.0).compareTo(
        (a['progress'] as double?) ?? 0.0,
      ),
    );
    final creditRatio = limit > 0 && !incompleteLimits ? used / limit : null;
    widgets['credit_utilization'] = content(
      incompleteLimits && hasKnownLimit
          ? 'Limits incomplete'
          : limit > 0
          ? '${(used * 100 / limit).round()}%'
          : 'No limit set',
      'Credit utilization',
      [
        row('Used', amount(used), progress: creditRatio),
        row(
          incompleteLimits && hasKnownLimit
              ? 'Known credit limits'
              : 'Credit limit',
          hasKnownLimit ? amount(limit) : 'Not set',
          route: '/cards',
        ),
        ...cardRows.take(4),
      ],
      status: limit > 0 && !incompleteLimits ? 'ready' : 'empty',
      kicker: limit > 0 && !incompleteLimits ? 'Total credit used' : null,
      subtitle: limit > 0 && !incompleteLimits
          ? '${amount(math.max(0, limit - used))} available across all cards'
          : 'Which credit cards am I using most?',
      tone: limit > 0 && !incompleteLimits && used * 100 > limit * 80
          ? 'negative'
          : 'neutral',
      period: 'Cards',
      progress: creditRatio,
      progressMeta: creditRatio != null
          ? {
              'left': '${amount(used)} of ${amount(limit)}',
              'right': '${amount(math.max(0, limit - used))} left',
              'tone': creditRatio >= 0.7
                  ? 'negative'
                  : (creditRatio >= 0.3 ? 'neutral' : 'positive'),
            }
          : null,
    );
    final saved = income - expense;
    final savingsRateValue = income > 0
        ? (saved / income).clamp(-1.0, 1.0)
        : 0.0;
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
      kicker: income > 0 ? 'Savings rate' : null,
      subtitle: income > 0
          ? '${(saved * 100 / income).round()}% of income saved · This month'
          : 'No transaction flow this month',
      badge: income > 0 ? signedAmount(saved) : null,
      tone: saved < 0 ? 'negative' : 'positive',
      period: 'This month',
      progress: income > 0 ? savingsRateValue.clamp(0.0, 1.0) : null,
      progressMeta: income > 0
          ? {
              'left': 'Net saved: ${signedAmount(saved)}',
              'right': '${(saved * 100 / income).round()}%',
              'tone': saved < 0 ? 'negative' : 'positive',
            }
          : null,
      pair: income > 0
          ? [
              {'label': 'Income', 'value': amount(income), 'tone': 'positive'},
              {
                'label': 'Expense',
                'value': amount(expense),
                'tone': 'negative',
              },
            ]
          : null,
    );
    // Mirror Flutter's TagCloudHomeWidget: signed net amounts
    // (income - expense), sorted descending by abs().
    final tags = <String, int>{};
    final tagCounts = <String, int>{};
    for (final t in records) {
      if (t.isExcludedFromReports || isHiddenInterest(state, t)) continue;
      final acc = accountById[t.accountId];
      if (acc == null || acc.isDeleted || !acc.includeInReports) continue;
      final isInc = incomeTypes.contains(t.type);
      final isExp = expenseTypes.contains(t.type);
      if (!isInc && !isExp) continue;
      final signed = isInc
          ? converted(t.amount).abs()
          : -converted(t.amount).abs();
      for (final rawTag in t.tags) {
        final tag = rawTag.trim();
        if (tag.isEmpty) continue;
        tags[tag] = (tags[tag] ?? 0) + signed;
        tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
      }
    }
    tags.removeWhere((_, total) => total == 0);
    final sortedTags = tags.keys.toList()
      ..sort((a, b) => tags[b]!.abs().compareTo(tags[a]!.abs()));
    String tagLabel(String t) => t.startsWith('#') ? t : '#$t';
    widgets['tag_cloud'] = content(
      tags.isEmpty ? 'No tags' : signedAmount(tags[sortedTags.first]!),
      tags.isEmpty
          ? 'No tagged records'
          : '${tagLabel(sortedTags.first)} · ${sortedTags.length} active tags',
      [
        for (final tag in sortedTags.take(6))
          row(
            tagLabel(tag),
            signedAmount(tags[tag]!),
            detail: tagCounts[tag] == 1
                ? '1 record'
                : '${tagCounts[tag]} records',
            route: '/?tab=1',
            tone: tags[tag]! > 0 ? 'positive' : 'negative',
          ),
      ],
      status: tags.isEmpty ? 'empty' : 'ready',
      tone: tags.isEmpty
          ? 'neutral'
          : (tags[sortedTags.first]! > 0 ? 'positive' : 'negative'),
      period: 'All time',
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
    const dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final last7Days = <Map<String, Object?>>[
      for (var i = 6; i >= 0; i--)
        () {
          final dayDate = addCalendarDays(today, -i);
          return {
            'label': dayLetters[(dayDate.weekday - 1).clamp(0, 6)],
            'spent': expenseDates.contains(dayDate),
            'today': i == 0,
          };
        }(),
    ];
    var noSpendThisMonth = 0;
    for (var day = 1; day <= now.day; day++) {
      if (!expenseDates.contains(DateTime(now.year, now.month, day))) {
        noSpendThisMonth++;
      }
    }
    widgets['no_spend_streak'] = content(
      '${math.max(0, streak)} days',
      'Completed no-spend days',
      [
        row('Best recorded streak', '$best days'),
        row('Zero-spend this month', '$noSpendThisMonth of ${now.day} days'),
        row('Spent today', amount(todayExpense)),
      ],
      status: records.isEmpty ? 'empty' : 'ready',
      kicker: 'Current streak',
      subtitle: records.isEmpty
          ? 'Discretionary spending discipline'
          : '$noSpendThisMonth of ${now.day} zero-spend days this month',
      period: 'Last 7 days',
      badge: 'Best $best d',
      days: records.isEmpty ? null : last7Days,
    );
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
    final wkTotal = weekday + weekend;
    final weekendPct = wkTotal > 0 ? (weekend * 100 / wkTotal).round() : 0;
    final weekdayPct = 100 - weekendPct;
    widgets['weekend_weekday'] = content(
      weekdayAvg > 0
          ? '${(weekendAvg / weekdayAvg).toStringAsFixed(1)}x'
          : 'Not available',
      wkTotal > 0
          ? '$weekendPct% weekend · $weekdayPct% weekday'
          : 'Weekend / weekday · last 30 days',
      [
        row('Weekday average', amount(weekdayAvg)),
        row('Weekend average', amount(weekendAvg)),
      ],
      status: weekdayAvg > 0 ? 'ready' : 'empty',
      kicker: weekdayAvg > 0 ? 'Weekend ratio' : null,
      subtitle: wkTotal > 0
          ? '$weekendPct% weekend · $weekdayPct% weekday'
          : 'Weekend / weekday · last 30 days',
      period: '30 days',
      splitPct: wkTotal > 0 ? weekday / wkTotal : null,
      progress: wkTotal > 0 ? weekday / wkTotal : null,
      progressMeta: wkTotal > 0
          ? {
              'left': 'Weekdays $weekdayPct%',
              'right': 'Weekends $weekendPct%',
              'tone': 'neutral',
            }
          : null,
      pair: wkTotal > 0
          ? [
              {
                'label': 'Weekdays ($weekdayPct%)',
                'value': amount(weekday),
                'tone': 'neutral',
              },
              {
                'label': 'Weekends ($weekendPct%)',
                'value': amount(weekend),
                'tone': weekendAvg > weekdayAvg ? 'negative' : 'positive',
              },
            ]
          : null,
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
  'no_spend_streak',
  'weekend_weekday',
];
