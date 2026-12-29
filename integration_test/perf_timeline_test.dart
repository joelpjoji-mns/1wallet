import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/transactions/transaction_row.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('Performance & Jank Benchmark (Timeline Traces)', () {
    testWidgets('captures frame timeline rendering real TransactionRow list', (
      tester,
    ) async {
      const account = Account(
        id: 'acc-perf',
        name: 'Checking',
        type: 'bank',
        currency: 'USD',
        openingBalance: Money(amountMinor: 500000, currency: 'USD'),
      );
      const category = Category(
        id: 'cat-food',
        name: 'Food',
        kind: 'expense',
        sortOrder: 0,
      );
      final baseTime = DateTime(2026, 12, 1, 12);
      final records = List.generate(
        100,
        (i) => TransactionRecord(
          id: 'tx-perf-$i',
          type: i % 5 == 0 ? 'income' : 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: account.id,
          categoryId: category.id,
          name: 'Merchant #$i',
          amount: Money(amountMinor: (1000 + i * 25), currency: 'USD'),
          baseAmount: Money(amountMinor: (1000 + i * 25), currency: 'USD'),
          occurredAt: baseTime.subtract(Duration(hours: i)),
        ),
      );
      final state = LedgerState(
        version: 18,
        userId: 'perf-user',
        preferences: const LedgerPreferences(
          baseCurrency: 'USD',
          displayCurrency: 'USD',
        ),
        accounts: const [account],
        categories: const [category],
        transactions: records,
        captureCandidates: const [],
      );

      await binding.traceAction(() async {
        final stopwatch = Stopwatch()..start();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ListView.builder(
                itemCount: records.length,
                itemBuilder: (context, index) => TransactionRow(
                  transaction: records[index],
                  state: state,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(
          stopwatch.elapsed.inMilliseconds,
          lessThan(const Duration(seconds: 4).inMilliseconds),
          reason: 'TransactionRow list rendering exceeded performance budget',
        );

        await tester.fling(find.byType(ListView), const Offset(0, -400), 1000);
        await tester.pumpAndSettle();
      }, reportKey: 'perf_timeline_summary');
    });
  });
}
