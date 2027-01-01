import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  accountBalanceMap,
  cashCurrencyBalancesForAccount,
  categoryAmounts,
  dailyCashflow,
  EXPENSE_TYPES,
  INACTIVE_STATUSES,
  INCOME_TYPES,
  rootCategoryFor,
  sortedTransactions,
  upcomingTransactions,
} from './ledgerSelectors.ts';
import type { Category, TransactionRecord } from './ledgerTypes.ts';
import { deepFreeze, makeAccount, makeTx, usd } from './testing/fixtures.ts';
import { forAll, type Random } from './testing/seededRandom.ts';

const COUNTER_TYPES = ['transfer', 'card_payment', 'loan_repayment'];
const ONE_SIDED_TYPES = [...INCOME_TYPES, ...EXPENSE_TYPES].filter((t) => !COUNTER_TYPES.includes(t));
const ACCOUNTS = deepFreeze([
  makeAccount({ id: 'bank', openingBalance: usd(500_00) }),
  makeAccount({ id: 'cash', type: 'cash', openingBalance: usd(40_00) }),
  makeAccount({ id: 'card', type: 'credit_card', openingBalance: usd(-120_00) }),
  makeAccount({ id: 'loan', type: 'loan', openingBalance: usd(-9000_00) }),
]);
const IDS = ACCOUNTS.map((a) => a.id);

function randomTx(random: Random, index: number, types: string[]): TransactionRecord {
  const type = random.pick(types);
  const accountId = random.pick(IDS);
  return makeTx({
    id: `tx-${index}`,
    type,
    status: random.pick(['cleared', 'pending', ...INACTIVE_STATUSES]),
    accountId,
    counterAccountId: COUNTER_TYPES.includes(type)
      ? random.pick(IDS.filter((id) => id !== accountId))
      : null,
    amount: usd(random.int(0, 500_00)),
  });
}

const ledgerOf = (types: string[]) => (random: Random) =>
  Array.from({ length: random.int(0, 30) }, (_, i) => randomTx(random, i, types));

const totalOf = (transactions: TransactionRecord[]) =>
  [...accountBalanceMap(ACCOUNTS, transactions).values()].reduce((sum, m) => sum + m.amountMinor, 0);
const OPENING_TOTAL = totalOf([]);

test('split category allocation preserves signed converted totals and stable remainders', () => {
  const transaction = makeTx({
    id: 'split',
    accountId: 'bank',
    amount: usd(3),
    splits: [
      { categoryId: 'food', amountMinor: 1 },
      { categoryId: 'rent', amountMinor: 1 },
      { categoryId: 'travel', amountMinor: 1 },
    ],
  });
  assert.deepEqual(categoryAmounts(transaction, -2), [
    { categoryId: 'food', amountMinor: -1 },
    { categoryId: 'rent', amountMinor: -1 },
    { categoryId: 'travel', amountMinor: 0 },
  ]);
  assert.deepEqual(categoryAmounts(makeTx({ id: 'plain', accountId: 'bank', categoryId: 'food' }), 100), [
    { categoryId: 'food', amountMinor: 100 },
  ]);
  for (const splits of [
    [{ categoryId: 'food', amountMinor: 4 }],
    [{ categoryId: 'food', amountMinor: 0 }],
    [{ categoryId: 'food', amountMinor: 1.5 }],
    [null],
    'invalid',
  ]) {
    assert.equal(categoryAmounts({ ...transaction, splits }, 2), null);
  }
});

test('balances: transfers, card payments and loan repayments never create or destroy money', () => {
  forAll({ seed: 2101, runs: 400 }, ledgerOf(COUNTER_TYPES), (transactions) => {
    assert.equal(totalOf(transactions), OPENING_TOTAL);
  });
});

test('balances: the total changes by exactly active income minus active one-sided expenses', () => {
  forAll(
    { seed: 2102, runs: 400 },
    ledgerOf([...COUNTER_TYPES, ...ONE_SIDED_TYPES]),
    (transactions) => {
      const expected = transactions
        .filter((t) => !INACTIVE_STATUSES.has(t.status) && !COUNTER_TYPES.includes(t.type))
        .reduce(
          (sum, t) => sum + (INCOME_TYPES.has(t.type) ? t.amount.amountMinor : -t.amount.amountMinor),
          OPENING_TOTAL,
        );
      assert.equal(totalOf(transactions), expected);
    },
  );
});

test('balances: order and inactive records do not affect any account', () => {
  forAll(
    { seed: 2103, runs: 200 },
    ledgerOf([...COUNTER_TYPES, ...ONE_SIDED_TYPES, 'adjustment']),
    (transactions) => {
      const active = transactions.filter((t) => !INACTIVE_STATUSES.has(t.status));
      assert.deepEqual(
        accountBalanceMap(ACCOUNTS, [...transactions].reverse()),
        accountBalanceMap(ACCOUNTS, active),
      );
    },
  );
});

test('balances: a cash account total equals its pockets, and a foreign pocket never leaks into it', () => {
  const cash = makeAccount({
    id: 'cash',
    type: 'cash',
    openingBalances: [usd(100_00), { amountMinor: 50_00, currency: 'EUR' }],
  });
  const spendEuros = makeTx({
    id: 'coffee',
    accountId: 'cash',
    amount: usd(4_00),
    originalAmount: { amountMinor: 3_50, currency: 'EUR' },
  });
  assert.deepEqual(cashCurrencyBalancesForAccount(cash, [spendEuros]), [
    usd(100_00),
    { amountMinor: 46_50, currency: 'EUR' },
  ]);
  assert.deepEqual(accountBalanceMap([cash], []).get('cash'), usd(100_00), 'no rate at all: EUR is left out');
  // Like Flutter, without a stored rate the pocket converts at the rate the
  // coffee was recorded at: 46.50 EUR × 4.00/3.50 = 53.14 USD.
  assert.deepEqual(accountBalanceMap([cash], [spendEuros]).get('cash'), usd(153_14));
  const rates = [{ base: 'EUR', quote: 'USD', rate: 1.2 }];
  assert.deepEqual(accountBalanceMap([cash], [spendEuros], rates).get('cash'), usd(155_80));
});

test('upcoming: includes both ends of the window and nothing outside it', () => {
  const from = Date.parse('2026-03-01T10:00:00.000Z');
  const at = (ms: number) => new Date(ms).toISOString();
  const end = from + 30 * 86_400_000;
  const plan = (id: string, ms: number, status = 'scheduled') =>
    makeTx({ id, accountId: 'bank', status, occurredAt: at(ms) });
  const transactions = [
    plan('after-end', end + 1),
    plan('at-end', end),
    plan('cleared', from + 5, 'cleared'),
    plan('paused', from + 10, 'paused'),
    plan('at-start', from),
    plan('before-start', from - 1),
    makeTx({ id: 'unreadable-date', accountId: 'bank', status: 'scheduled', occurredAt: 'soon' }),
  ];
  const ids = upcomingTransactions(transactions, at(from), 30).map((t) => t.id);
  assert.deepEqual(ids, ['at-start', 'paused', 'at-end']);
  assert.deepEqual(upcomingTransactions(transactions, 'not a date', 30), []);
});

test('categories: the root lookup ends for self-parents, loops and missing parents', () => {
  const category = (id: string, parentId: string | null): Category => ({
    id, parentId, name: id, kind: 'expense', isArchived: false, sortOrder: 0,
  });
  const all = [
    category('root', null), category('child', 'root'), category('grandchild', 'child'),
    category('self', 'self'),
    category('a', 'b'), category('b', 'c'), category('c', 'a'),
    category('orphan', 'deleted'),
  ];
  const byId = new Map(all.map((c) => [c.id, c] as const));
  const rootOf = (id: string) => rootCategoryFor(byId.get(id)!, byId).id;
  assert.equal(rootOf('grandchild'), 'root');
  assert.equal(rootOf('self'), 'self');
  assert.equal(rootOf('orphan'), 'orphan');
  for (const id of ['a', 'b', 'c']) assert.ok(['a', 'b', 'c'].includes(rootOf(id)));
});

test('selectors never modify the wallet they are given', () => {
  const transactions = deepFreeze(
    ['transfer', 'expense', 'income', 'adjustment'].map((type, i) =>
      makeTx({ id: type, type, accountId: 'bank', counterAccountId: 'cash', occurredAt: `2026-03-0${i + 1}T00:00:00.000Z` }),
    ),
  );
  const rates = deepFreeze([{ base: 'EUR', quote: 'USD', rate: 1.2 }]);
  accountBalanceMap(ACCOUNTS, transactions, rates, 'USD');
  dailyCashflow(transactions, rates, 'EUR', 'USD');
  upcomingTransactions(transactions, '2026-03-01T00:00:00.000Z', 30, ACCOUNTS, rates, 'USD');
  assert.deepEqual(sortedTransactions(transactions).map((t) => t.id), ['adjustment', 'income', 'expense', 'transfer']);
});

test('balances: without a stored rate a foreign record converts at the rate it was recorded at', () => {
  const bank = makeAccount({ id: 'bank', openingBalance: usd(100_00) });
  const eur = (amountMinor: number) => ({ amountMinor, currency: 'EUR' });
  const dinner = makeTx({ id: 'dinner', accountId: 'bank', amount: eur(25_00), baseAmount: usd(27_50) });
  // Flutter shows USD 72.50; the raw 25 EUR must never be counted as 25 USD,
  // and it must not be ignored either.
  assert.deepEqual(accountBalanceMap([bank], [dinner]).get('bank'), usd(72_50));
  const later = makeTx({
    id: 'later', accountId: 'bank', amount: eur(10_00), baseAmount: usd(12_00), occurredAt: '2026-03-20T12:00:00.000Z',
  });
  // The newest recorded rate wins (1.20), like Flutter's inferred rate.
  assert.deepEqual(accountBalanceMap([bank], [dinner, later]).get('bank'), usd(100_00 - 30_00 - 12_00));
  // A stored rate still comes first.
  const rates = [{ base: 'EUR', quote: 'USD', rate: 1.0 }];
  assert.deepEqual(accountBalanceMap([bank], [dinner], rates).get('bank'), usd(75_00));
  // A planned record does not set the rate.
  const planned = { ...later, status: 'scheduled' };
  assert.deepEqual(accountBalanceMap([bank], [dinner, planned]).get('bank'), usd(72_50));
});
