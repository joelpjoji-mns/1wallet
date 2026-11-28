import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/home/home_history_link.dart';
import 'package:one_wallet_flutter/src/features/transactions/transactions_screen.dart';
import 'package:one_wallet_flutter/src/utils/date_range_utils.dart';

void main() {
  group('historyDateFilterForWidgetPeriod', () {
    test('maps presets History understands', () {
      expect(historyDateFilterForWidgetPeriod('This month'), 'this_month');
      expect(historyDateFilterForWidgetPeriod('thisMonth'), 'this_month');
      expect(historyDateFilterForWidgetPeriod('All time'), 'all');
      expect(historyDateFilterForWidgetPeriod('This year'), 'this_year');
    });

    test('pins Last month to the full previous month', () {
      final now = DateTime.now();
      final key = historyDateFilterForWidgetPeriod('Last month');
      final range = parseCustomDateRange(key);
      expect(range, isNotNull);
      expect(range!.start, DateTime(now.year, now.month - 1));
      expect(range.end, DateTime(now.year, now.month, 0));
    });

    test('keeps a custom widget range', () {
      final key = formatCustomDateRangeKey(
        DateTimeRange(start: DateTime(2024, 1, 5), end: DateTime(2024, 2, 1)),
      );
      expect(historyDateFilterForWidgetPeriod(key), key);
    });
  });

  group('historyCategoryMatchIds', () {
    final state = emptyLedgerState().copyWith(
      categories: const [
        Category(id: 'food', name: 'Food', kind: 'expense'),
        Category(
          id: 'dining',
          name: 'Dining',
          kind: 'expense',
          parentId: 'food',
        ),
        Category(id: 'cafe', name: 'Cafe', kind: 'expense', parentId: 'dining'),
      ],
    );

    test('a category includes every level below it', () {
      expect(historyCategoryMatchIds(state, ['food']), {
        'food',
        'dining',
        'cafe',
      });
      expect(historyCategoryMatchIds(state, ['dining']), {'dining', 'cafe'});
    });

    test('an exact id matches only that category', () {
      expect(
        historyCategoryMatchIds(state, ['${kExactCategoryFilterPrefix}food']),
        {'food'},
      );
    });
  });
}
