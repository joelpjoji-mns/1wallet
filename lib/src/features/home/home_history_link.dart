import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../transactions/transactions_screen.dart';
import 'home_screen.dart';
import 'home_widget_models.dart';

/// Converts a home widget period (e.g. "Last month", "2 weeks", a custom key)
/// into a History date filter that covers exactly the same days.
String historyDateFilterForWidgetPeriod(String period) {
  if (period.startsWith('custom:') || period.startsWith('Custom:')) {
    return parseCustomDateRange(period) == null ? 'all' : period;
  }
  final label = homeWidgetDateLabels[period] ?? period;
  switch (label) {
    case 'Today':
      return 'today';
    case 'This week':
      return 'this_week';
    case 'This month':
      return 'this_month';
    case '30 days':
      return '30_days';
    case '6 months':
      return '6_months';
    case 'This year':
      return 'this_year';
    case 'All time':
    case 'Custom range':
      return 'all';
  }
  // History has no preset for these, so pin the same days as a custom range.
  final range = homeWidgetDateRange(label);
  final lastDay = DateTime(range.end.year, range.end.month, range.end.day - 1);
  if (lastDay.isBefore(range.start)) return 'all';
  return formatCustomDateRangeKey(
    DateTimeRange(start: range.start, end: lastDay),
  );
}

/// Points History at what a home widget is showing, then switches to it.
///
/// Every History filter is set so nothing left over from earlier browsing
/// hides records. Pass [keepAccount] when the widget itself follows the
/// selected account; otherwise the account filter is cleared so History
/// shows the same records the widget counted.
void openHistoryFromWidget(
  WidgetRef ref,
  ValueChanged<int> onTabSelected, {
  required String period,
  String type = 'all',
  Set<String> categoryIds = const {},
  String tag = 'all',
  bool keepAccount = false,
}) {
  ref.read(transactionsTypeFilterProvider.notifier).state = type;
  ref.read(transactionsDateFilterProvider.notifier).state =
      historyDateFilterForWidgetPeriod(period);
  ref.read(transactionsStatusFilterProvider.notifier).state = 'all';
  ref.read(transactionsTagFilterProvider.notifier).state = tag;
  ref.read(transactionsCategoryFilterProvider.notifier).state = categoryIds;
  if (!keepAccount) {
    ref.read(homeSelectedAccountProvider.notifier).state = null;
  }
  onTabSelected(1);
}

/// Opens History over all time showing only records of [accountId],
/// [categoryIds] (with their subcategories) and/or [tag]. Used by screens
/// outside the home tabs, such as a record's details.
void showInHistory(
  BuildContext context,
  WidgetRef ref, {
  String? accountId,
  Set<String> categoryIds = const {},
  String tag = 'all',
}) {
  ref.read(transactionsTypeFilterProvider.notifier).state = 'all';
  ref.read(transactionsDateFilterProvider.notifier).state = 'all';
  ref.read(transactionsStatusFilterProvider.notifier).state = 'all';
  ref.read(transactionsTagFilterProvider.notifier).state = tag;
  ref.read(transactionsCategoryFilterProvider.notifier).state = categoryIds;
  ref.read(homeSelectedAccountProvider.notifier).state = accountId;
  context.go('/?tab=1');
}
