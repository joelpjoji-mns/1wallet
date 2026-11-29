import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';

import 'fixtures/sample_ledger.dart';

void main() {
  test('a card bill payment moves balances but is not spending', () {
    final withPayment = sampleLedgerState();
    final withoutPayment = withPayment.copyWith(
      transactions: [
        for (final t in withPayment.transactions)
          if (t.id != 'tx-card-payment') t,
      ],
    );
    final payment = withPayment.transactions.firstWhere(
      (t) => t.id == 'tx-card-payment',
    );
    final amount = payment.amount.amountMinor;

    expect(
      flowForPeriod(withPayment, 'all').expense.amountMinor,
      flowForPeriod(withoutPayment, 'all').expense.amountMinor,
    );

    int balance(state, String id) =>
        accountBalance(state, accountById(state, id)!).amountMinor;
    expect(
      balance(withPayment, 'acc-bank'),
      balance(withoutPayment, 'acc-bank') - amount,
    );
    expect(
      balance(withPayment, 'acc-card'),
      balance(withoutPayment, 'acc-card') + amount,
    );

    expect(
      flowForPeriod(
        withPayment,
        'all',
        accountId: 'acc-bank',
      ).expense.amountMinor,
      greaterThan(
        flowForPeriod(
          withoutPayment,
          'all',
          accountId: 'acc-bank',
        ).expense.amountMinor,
      ),
    );
  });
}
