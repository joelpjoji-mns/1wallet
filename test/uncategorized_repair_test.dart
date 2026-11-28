// Covers the TEMPORARY one-time repair; delete with uncategorized_repair.dart.
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/uncategorized_repair.dart';

import 'fixtures/sample_ledger.dart';

void main() {
  final base = sampleLedgerState();
  final expense = base.transactions.firstWhere((t) => t.type == 'expense');
  final income = base.transactions.firstWhere((t) => t.type == 'income');
  const misc = Category(id: 'cat-misc', name: 'Miscellaneous', kind: 'expense');
  const uncategorized = Category(
    id: 'cat-uncategorized',
    name: 'Uncategorized',
    kind: 'expense',
    parentId: 'cat-misc',
  );
  final known = base.categories.firstWhere((c) => c.kind == 'expense');

  LedgerState walletWith(List<TransactionRecord> transactions) => base.copyWith(
    categories: [...base.categories, misc, uncategorized],
    transactions: transactions,
  );

  test('moves expenses with a missing or unknown category', () {
    final state = walletWith([
      TransactionRecord(
        id: 'none',
        type: 'expense',
        status: 'cleared',
        source: 'manual',
        accountId: expense.accountId,
        amount: expense.amount,
        baseAmount: expense.baseAmount,
        occurredAt: expense.occurredAt,
      ),
      expense.copyWith(id: 'orphan', categoryId: 'imported-gone'),
      expense.copyWith(id: 'kept', categoryId: known.id),
      income.copyWith(id: 'income', categoryId: 'imported-gone'),
    ]);
    final byId = {
      for (final t in assignUncategorizedExpenses(state).transactions)
        t.id: t.categoryId,
    };
    expect(byId['none'], 'cat-uncategorized');
    expect(byId['orphan'], 'cat-uncategorized');
    expect(byId['kept'], known.id);
    expect(byId['income'], 'imported-gone');
  });

  test('leaves the wallet alone without an Uncategorized category', () {
    final state = base.copyWith(
      categories: base.categories
          .where((c) => c.name.toLowerCase() != 'uncategorized')
          .toList(),
      transactions: [expense.copyWith(categoryId: 'imported-gone')],
    );
    expect(identical(assignUncategorizedExpenses(state), state), isTrue);
  });
}
