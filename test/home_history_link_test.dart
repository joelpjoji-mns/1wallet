import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/home/home_screen.dart';
import 'package:one_wallet_flutter/src/features/transactions/transaction_detail_screen.dart';
import 'package:one_wallet_flutter/src/features/home/home_history_link.dart';
import 'package:one_wallet_flutter/src/features/transactions/transactions_screen.dart';
import 'package:one_wallet_flutter/src/utils/date_range_utils.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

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

  testWidgets('tapping a tag on a record opens History for that tag', (
    tester,
  ) async {
    LedgerProvidersConfig.disableAutoBackup = true;
    SharedPreferences.setMockInitialValues({});
    const tag = 'groceries';
    final sample = sampleLedgerState();
    final record = sample.transactions.first.copyWith(tags: const [tag]);
    final base = sample.copyWith(
      transactions: [record, ...sample.transactions.skip(1)],
    );
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
    );
    addTearDown(container.dispose);
    await container.read(ledgerProvider.notifier).restoreLedgerState(base);
    container.read(transactionsDateFilterProvider.notifier).state = 'month';
    container.read(homeSelectedAccountProvider.notifier).state = 'acc-x';
    final router = GoRouter(
      initialLocation: '/detail',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              Text('tab ${state.uri.queryParameters['tab'] ?? ''}'),
        ),
        GoRoute(
          path: '/detail',
          builder: (context, state) =>
              TransactionDetailScreen(transactionId: record.id),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final chip = find.textContaining(tag).last;
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(find.text('tab 1'), findsOneWidget);
    expect(container.read(transactionsTagFilterProvider), tag);
    expect(container.read(transactionsDateFilterProvider), 'all');
    expect(container.read(homeSelectedAccountProvider), isNull);
  });
}
