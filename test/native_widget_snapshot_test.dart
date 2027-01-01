import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/services/native_widget_snapshot.dart';

void main() {
  final now = DateTime(2026, 11, 30, 12);
  const usd = Money(amountMinor: 10000, currency: 'USD');
  final empty = emptyLedgerState(userId: 'test-user').copyWith(
    preferences: emptyLedgerState(userId: 'test-user').preferences
        .copyWith(displayCurrency: 'USD'),
  );
  const account = Account(
    id: 'bank',
    name: 'Everyday account',
    type: 'bank',
    currency: 'USD',
    openingBalance: usd,
  );
  TransactionRecord transaction(
    String id, {
    String type = 'expense',
    String status = 'posted',
    Money value = usd,
    DateTime? date,
    String? counter,
  }) => TransactionRecord(
    id: id,
    type: type,
    status: status,
    source: 'manual',
    accountId: account.id,
    counterAccountId: counter,
    amount: value,
    baseAmount: value,
    occurredAt: date ?? now.subtract(const Duration(days: 2)),
  );
  Map<String, dynamic> widgets(LedgerState state) =>
      (jsonDecode(jsonEncode(buildNativeWidgetSnapshot(state, now: now)))
              as Map<String, dynamic>)['widgets']
          as Map<String, dynamic>;

  test('empty wallet and undefined metrics never fabricate financial data', () {
    final data = widgets(empty);
    expect(data.length, 17);
    expect(data['balance']['value'], 'No accounts');
    expect(data['balance']['status'], 'empty');
    expect(data['safe']['value'], 'Not available');
    expect(data.containsKey('cash_burn_runway'), isFalse);
    expect(data['credit_utilization']['value'], 'No limit set');
    expect(data['credit_utilization']['rows'][1]['value'], 'Not set');
    expect(data['savings_rate']['value'], 'Not available');
    expect(data['no_spend_streak']['rows'][0]['value'], '0 days');
  });

  test('privacy and all unavailable sessions export no financial payload', () {
    final state = empty.copyWith(accounts: [account]);
    for (final availability in NativeWidgetAvailability.values.where(
      (value) => value != NativeWidgetAvailability.ready,
    )) {
      final snapshot = buildNativeWidgetSnapshot(
        state,
        now: now,
        availability: availability,
      );
      expect(snapshot.containsKey('widgets'), isFalse);
      expect(snapshot['availability'], availability.name);
    }
    final hidden = buildNativeWidgetSnapshot(
      state.copyWith(
        preferences: state.preferences.copyWith(privacyModeEnabled: true),
      ),
      now: now,
    );
    expect(hidden['availability'], 'private');
    expect(hidden.containsKey('widgets'), isFalse);
  });

  test(
    'partial credit limits never produce a misleading utilization ratio',
    () {
      final data = widgets(
        empty.copyWith(
          accounts: [
            account.copyWith(
              id: 'known',
              type: 'credit_card',
              creditLimit: usd,
              openingBalance: const Money(amountMinor: -5000, currency: 'USD'),
            ),
            account.copyWith(
              id: 'unknown',
              type: 'credit_card',
              openingBalance: const Money(amountMinor: -2000, currency: 'USD'),
            ),
          ],
        ),
      );
      expect(data['credit_utilization']['value'], 'Limits incomplete');
      expect(
        data['credit_utilization']['rows'][0].containsKey('progress'),
        isFalse,
      );
      expect(
        data['credit_utilization']['rows'][1]['label'],
        'Known credit limits',
      );
      expect(
        data['credit_utilization']['rows'][1]['value'],
        formatMoney(usd, empty.preferences.locale),
      );
    },
  );

  test(
    'missing exchange rates produce explicit errors rather than wrong totals',
    () {
      final data = widgets(
        empty.copyWith(
          accounts: [
            account.copyWith(
              currency: 'ZZZ',
              openingBalance: const Money(amountMinor: 90000, currency: 'ZZZ'),
            ),
          ],
        ),
      );

      for (final id in nativeFinancialWidgetIds) {
        expect(data[id]['status'], 'error', reason: id);
        expect(data[id]['value'], 'Unavailable', reason: id);
      }
      expect(data['quick_actions']['status'], 'ready');
      expect(data['pending_review']['value'], '0');
    },
  );

  test(
    'a valid first account cannot hide a missing rate in another account',
    () {
      final data = widgets(
        empty.copyWith(
          accounts: [
            account,
            account.copyWith(
              id: 'foreign',
              showOnHome: false,
              currency: 'JPY',
              openingBalance: const Money(
                amountMinor: 1000000,
                currency: 'JPY',
              ),
            ),
          ],
        ),
      );
      expect(data['balance']['status'], 'error');
      expect(data['balance']['value'], 'Unavailable');
      expect(data['quick_actions']['status'], 'ready');
    },
  );

  test(
    'native category totals allocate split lines without doubling the balance',
    () {
      final spend =
          transaction(
            'split',
            value: const Money(amountMinor: 1000, currency: 'USD'),
          ).copyWith(
            splits: const [
              TransactionSplit(categoryId: 'food', amountMinor: 600),
              TransactionSplit(categoryId: 'bills', amountMinor: 400),
            ],
          );
      final state = empty.copyWith(
        accounts: [account],
        categories: const [
          Category(id: 'food', name: 'Food', kind: 'expense'),
          Category(id: 'bills', name: 'Bills', kind: 'expense'),
        ],
        transactions: [spend],
      );
      final data = widgets(state);
      final rows = data['top_categories']['rows'] as List;
      expect(rows.map((dynamic row) => row['label']), ['Food', 'Bills']);
      expect(rows.map((dynamic row) => row['value']), [
        formatMoney(
          const Money(amountMinor: -600, currency: 'USD'),
          state.preferences.locale,
        ),
        formatMoney(
          const Money(amountMinor: -400, currency: 'USD'),
          state.preferences.locale,
        ),
      ]);
      expect(
        data['balance']['value'],
        formatMoney(
          const Money(amountMinor: 9000, currency: 'USD'),
          state.preferences.locale,
        ),
      );
    },
  );

  test('negative savings, large balances and non-two-decimal currencies stay exact', () {
    final state = empty.copyWith(
      accounts: [
        account.copyWith(
          openingBalance: const Money(
            amountMinor: -123456789012345,
            currency: 'USD',
          ),
        ),
      ],
      transactions: [
        transaction(
          'income',
          type: 'income',
          value: const Money(amountMinor: 100, currency: 'USD'),
        ),
        transaction(
          'spend',
          value: const Money(amountMinor: 200, currency: 'USD'),
        ),
      ],
    );
    final data = widgets(state);
    expect(
      data['balance']['value'],
      formatMoney(totalBalance(state), state.preferences.locale),
    );
    expect(data['balance']['tone'], 'negative');
    expect(data['savings_rate']['value'], '-100%');
    expect(
      data['savings_rate']['rows'][0]['value'],
      formatMoney(
        const Money(amountMinor: -100, currency: 'USD'),
        state.preferences.locale,
      ),
    );
    final jpy = empty.copyWith(
      preferences: empty.preferences.copyWith(displayCurrency: 'JPY'),
      accounts: [
        account.copyWith(
          currency: 'JPY',
          openingBalance: const Money(amountMinor: 123456789, currency: 'JPY'),
        ),
      ],
    );
    expect(
      widgets(jpy)['balance']['value'],
      formatMoney(
        const Money(amountMinor: 123456789, currency: 'JPY'),
        jpy.preferences.locale,
      ),
    );
  });

  test(
    'plans do not inflate spending and transfers do not alter net worth trend',
    () {
      final baseline = empty.copyWith(
        accounts: [
          account,
          account.copyWith(
            id: 'card',
            type: 'credit_card',
            openingBalance: const Money(amountMinor: -20000, currency: 'USD'),
          ),
        ],
      );
      final state = baseline.copyWith(
        transactions: [
          transaction('bill', type: 'card_payment', counter: 'card'),
          transaction('plan', status: 'scheduled'),
          transaction('paused', status: 'paused'),
          transaction('void', status: 'void'),
        ],
      );
      final data = widgets(state);
      expect(
        data['balance']['rows'][2]['value'],
        widgets(baseline)['balance']['rows'][2]['value'],
      );
      expect(data['balance_trend']['chart'], everyElement(0.0));
      expect(data['recent']['rows'].length, 1);
      expect(data['upcoming']['rows'].length, 1);
      expect(data['recent']['rows'][0]['value'], isNot(startsWith('-')));
    },
  );

  test('tap routes preserve record ids and expose each quick action', () {
    final data = widgets(
      empty.copyWith(
        accounts: [account.copyWith(id: 'bank /1')],
        transactions: [transaction('record /1')],
      ),
    );
    expect(data['accounts']['rows'][0]['route'], '/account/bank%20%2F1');
    expect(data['recent']['rows'][0]['route'], '/transaction/record%20%2F1');
    expect(data['recent']['value'], data['recent']['rows'][0]['value']);
    expect(data['recent']['tone'], 'negative');
    expect(data['quick_actions']['rows'].map((dynamic row) => row['route']), [
      '/add?type=expense',
      '/add?type=income',
      '/add?scan=1',
      '/review',
    ]);
  });

  test(
    'no-spend streak uses observed history rather than a fabricated best',
    () {
      final data = widgets(
        empty.copyWith(
          accounts: [account],
          transactions: [
            transaction('old', date: DateTime(2026, 11, 24)),
            transaction('recent', date: DateTime(2026, 11, 27)),
          ],
        ),
      );
      expect(data['no_spend_streak']['value'], '2 days');
      expect(data['no_spend_streak']['rows'][0]['value'], '2 days');
    },
  );

  test('spending today ends the current streak without erasing its best', () {
    final data = widgets(
      empty.copyWith(
        accounts: [account],
        transactions: [
          transaction('old', date: DateTime(2026, 11, 24)),
          transaction('recent', date: DateTime(2026, 11, 27)),
          transaction('today', date: now),
        ],
      ),
    );
    expect(data['no_spend_streak']['value'], '0 days');
    expect(data['no_spend_streak']['rows'][0]['value'], '2 days');
  });

  test(
    'last-day daily allowance uses a calendar day, never a zero divisor',
    () {
      final date = DateTime(2026, 3, 31, 12);
      final state = empty.copyWith(
        accounts: [account],
        transactions: [
          transaction('income', type: 'income', date: DateTime(2026, 3, 1)),
        ],
      );

      final data = jsonDecode(
        jsonEncode(buildNativeWidgetSnapshot(state, now: date)),
      ) as Map<String, dynamic>;
      expect(
        data['widgets']['safe']['value'],
        formatMoney(usd, state.preferences.locale),
      );
      expect(data['widgets']['safe']['summary'], contains('1 day left'));
    },
  );

  test(
    'a record exactly at snapshot time is included in the net-worth change',
    () {
      final data = widgets(
        empty.copyWith(
          accounts: [account],
          transactions: [transaction('now', date: now)],
        ),
      );
      expect(
        data['balance_trend']['rows'][0]['value'],
        formatMoney(
          const Money(amountMinor: -10000, currency: 'USD'),
          empty.preferences.locale,
        ),
      );
    },
  );

  test('top_categories uses signed net amounts sorted by abs and rolls up subcategories', () {
    const salary = Category(id: 'cat-sal', name: 'Salary', kind: 'income');
    const home = Category(
      id: 'cat-home',
      name: 'Home & bills',
      kind: 'expense',
    );
    const rent = Category(
      id: 'cat-rent',
      name: 'Rent',
      kind: 'expense',
      parentId: 'cat-home',
    );
    final state = empty.copyWith(
      accounts: [account],
      categories: [salary, home, rent],
      transactions: [
        transaction(
          'sal-in',
          type: 'income',
          value: const Money(amountMinor: 50000, currency: 'USD'),
        ).copyWith(categoryId: 'cat-sal'),
        transaction(
          'rent-out',
          type: 'expense',
          value: const Money(amountMinor: 30000, currency: 'USD'),
        ).copyWith(categoryId: 'cat-rent'),
        transaction(
          'home-refund',
          type: 'income',
          value: const Money(amountMinor: 5000, currency: 'USD'),
        ).copyWith(categoryId: 'cat-home'),
        transaction(
          'food-out',
          type: 'expense',
          value: const Money(amountMinor: 10000, currency: 'USD'),
        ),
      ],
    );
    final data = widgets(state);
    final top = data['top_categories'] as Map<String, dynamic>;
    final rows = top['rows'] as List<dynamic>;
    expect(top['summary'], 'Net this month');
    expect(top['period'], 'This month');
    // Salary (+500), Home & bills (-250 net), Uncategorized (-100) => net +150
    expect(top['value'], startsWith('+'));
    expect(top['tone'], 'positive');
    expect(rows.length, 3);
    expect(rows[0]['label'], 'Salary');
    expect(rows[0]['value'], startsWith('+'));
    expect(rows[0]['tone'], 'positive');
    expect(rows[1]['label'], 'Home & bills');
    expect(rows[1]['value'], startsWith('-'));
    expect(rows[1]['tone'], 'negative');
    expect(rows[2]['label'], 'Uncategorized');
    expect(rows[2]['value'], startsWith('-'));
    expect(rows[2]['tone'], 'negative');
    // progress sums to ~1.0 across abs values (500 + 250 + 100 = 850)
    final progressSum = rows.fold<double>(
      0.0,
      (sum, r) =>
          sum + ((r as Map<String, dynamic>)['progress'] as num).toDouble(),
    );
    expect(progressSum, closeTo(1.0, 0.001));
  });

  test(
    'account_groups groups by account.type sorted by abs with singular count',
    () {
      const savings = Account(
        id: 'sav',
        name: 'Emergency',
        type: 'savings',
        currency: 'USD',
        openingBalance: Money(amountMinor: 50000, currency: 'USD'),
      );
      final data = widgets(empty.copyWith(accounts: [account, savings]));
      final groups = data['account_groups'] as Map<String, dynamic>;
      final rows = groups['rows'] as List<dynamic>;
      expect(rows.length, 2);
      expect(rows[0]['detail'], '1 account');
      expect(groups['summary'], contains('2 accounts in 2 groups'));
    },
  );

  test('tag_cloud uses signed net amounts sorted by abs with # prefix', () {
    final state = empty.copyWith(
      accounts: [account],
      transactions: [
        transaction(
          't1',
          type: 'income',
          value: const Money(amountMinor: 25000, currency: 'USD'),
        ).copyWith(tags: ['side']),
        transaction(
          't2',
          type: 'expense',
          value: const Money(amountMinor: 10000, currency: 'USD'),
        ).copyWith(tags: ['side']),
        transaction(
          't3',
          type: 'expense',
          value: const Money(amountMinor: 40000, currency: 'USD'),
        ).copyWith(tags: ['travel']),
      ],
    );
    final rows =
        (widgets(state)['tag_cloud'] as Map<String, dynamic>)['rows']
            as List<dynamic>;
    expect(rows[0]['label'], '#travel');
    expect(rows[0]['tone'], 'negative');
    expect(rows[1]['label'], '#side');
    expect(rows[1]['tone'], 'positive');
    expect(rows[1]['value'], startsWith('+'));
  });

  test(
    'rich chart axes, bars, progress meta, and headers are exported for parity',
    () {
      final state = empty.copyWith(
        accounts: [account],
        transactions: [
          transaction(
            'inc',
            type: 'income',
            date: DateTime(2026, 11, 5),
            value: const Money(amountMinor: 100000, currency: 'USD'),
          ),
          transaction(
            'exp',
            type: 'expense',
            date: DateTime(2026, 11, 28),
            value: const Money(amountMinor: 40000, currency: 'USD'),
          ),
        ],
      );
      final data = widgets(state);
      final trend = data['balance_trend'] as Map<String, dynamic>;
      final chartMeta = trend['chartMeta'] as Map<String, dynamic>;
      expect(
        (chartMeta['yTicks'] as List<dynamic>).length,
        greaterThanOrEqualTo(2),
      );
      expect(
        (chartMeta['xTicks'] as List<dynamic>).length,
        greaterThanOrEqualTo(2),
      );
      expect((chartMeta['xTicks'] as List<dynamic>).last['label'], 'Now');
      expect((chartMeta['points'] as List<dynamic>).length, 31);
      expect(trend['kicker'], 'Net worth');
      expect(trend['subtitle'], isNotEmpty);

      final safe = data['safe'] as Map<String, dynamic>;
      expect(safe['kicker'], "Today's allowance");
      expect(
        (safe['progressMeta'] as Map<String, dynamic>)['left'],
        startsWith('Spent today:'),
      );
      expect(
        (safe['progressMeta'] as Map<String, dynamic>)['right'],
        endsWith('% used'),
      );

      final calendar = data['calendar'] as Map<String, dynamic>;
      expect((calendar['bars'] as List<dynamic>).length, 7);
      expect(calendar['barsMaxLabel'], isNotEmpty);
    },
  );
}
