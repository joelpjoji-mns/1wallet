import assert from 'node:assert/strict';
import { after, test } from 'node:test';

import { applyAccountPatch } from './accountPatch.ts';
import { cashCurrencyBalancesForAccount } from './ledgerSelectors.ts';
import type { Account, ExchangeRateRecord, TransactionRecord } from './ledgerTypes.ts';
import { buildTransactionPatch, type TransactionEditInput } from './transactionEdit.ts';
import { startApp } from './testing/appHarness.mjs';
import { deepFreeze, makeAccount, makeSnapshot, makeTx, usd } from './testing/fixtures.ts';
import { knownIssue } from './testing/knownIssue.ts';

const app = await startApp();
const { transactionToFormValue } = await import('../components/TransactionModal.tsx');
after(() => app.close());

const eur = (amountMinor: number) => ({ amountMinor, currency: 'EUR' });

const ACCOUNTS = deepFreeze([
  makeAccount({ id: 'bank' }),
  makeAccount({ id: 'savings' }),
  makeAccount({ id: 'card', type: 'credit_card' }),
  makeAccount({ id: 'loan', type: 'loan' }),
  makeAccount({ id: 'euro', currency: 'EUR' }),
  makeAccount({ id: 'yen', currency: 'JPY' }),
]);

/** Builds the patch exactly as HistoryPage does: record, form, edits, builder. */
function submit(
  existing: TransactionRecord | undefined,
  changes: Partial<TransactionEditInput>,
  { accounts = ACCOUNTS, rates = [] }: { accounts?: Account[]; rates?: ExchangeRateRecord[] } = {},
) {
  const input = { ...transactionToFormValue(existing), ...changes } as TransactionEditInput;
  return buildTransactionPatch({
    input: deepFreeze(input), existing, accounts, exchangeRates: rates, baseCurrency: 'USD',
  });
}

function saved(...args: Parameters<typeof submit>): TransactionRecord {
  const result = submit(...args);
  if (!('patch' in result)) throw new Error(`edit was refused: ${result.error}`);
  return { ...args[0]!, ...result.patch };
}

/** A record with a distinctive value in every optional field and an unknown one. */
function richTx(overrides: Partial<TransactionRecord>): TransactionRecord {
  return deepFreeze(makeTx({
    id: 'tx',
    accountId: 'bank',
    amount: usd(100_00),
    baseAmount: usd(99_50),
    counterAmount: null,
    fxRate: null,
    counterAccountId: null,
    categoryId: null,
    name: 'Before',
    notes: 'Original note',
    locationLabel: 'Harbour',
    paymentMethod: 'upi',
    importBatchId: 'batch-1',
    recurrenceFrequency: 'weekly',
    recurrenceInterval: 2,
    recurrenceDaysOfWeek: [1, 4],
    recurrenceEndDate: '2027-01-01T00:00:00.000',
    recurrenceLimit: 9,
    attachments: [{ id: 'att', source: 'camera', name: 'r.jpg', uri: 'file:///r.jpg', futureKey: 1 }],
    tags: ['trip', 'work'],
    isReimbursable: true,
    isTaxDeductible: true,
    isExcludedFromReports: true,
    sourceConfidence: 0.8,
    externalRef: 'ref-1',
    originalTransactionId: 'parent',
    postMode: 'manual',
    futureField: { nested: [1, { deep: true }] },
    ...overrides,
  }));
}

const RECORDS: TransactionRecord[] = [
  richTx({ type: 'expense', categoryId: 'food' }),
  richTx({ type: 'income', categoryId: 'salary' }),
  richTx({ type: 'refund', categoryId: 'salary' }),
  richTx({ type: 'adjustment', amount: usd(-100_00), baseAmount: usd(-99_50) }),
  richTx({ type: 'transfer', counterAccountId: 'savings', counterAmount: usd(100_00) }),
  richTx({ type: 'card_payment', counterAccountId: 'card', counterAmount: usd(100_00) }),
  richTx({ type: 'loan_repayment', counterAccountId: 'loan', counterAmount: usd(100_00), categoryId: 'emi' }),
  richTx({ type: 'transfer', counterAccountId: 'euro', counterAmount: eur(92_00), fxRate: 0.92 }),
];

test('editing: changing one field leaves every other field of every record type untouched', () => {
  const edits: Partial<TransactionRecord>[] = [
    { name: 'After' },
    { name: null },
    { notes: 'New note' },
    { status: 'pending' },
    { recurrenceFrequency: 'monthly' },
    { occurredAt: '2026-04-02T08:15:00.000Z' },
  ];
  for (const record of RECORDS) {
    for (const edit of edits) {
      const changes = Object.fromEntries(Object.entries(edit).map(([k, v]) => [k, v ?? '']));
      assert.deepEqual(
        saved(record, changes),
        { ...record, ...edit },
        `${record.type} to ${record.counterAccountId}: ${JSON.stringify(edit)}`,
      );
    }
  }
});

test('editing: a new amount moves the amount fields only, on both legs of a same-currency record', () => {
  for (const record of RECORDS.slice(0, 7)) {
    const edited = saved(record, { amountMajor: '12.34' });
    assert.deepEqual(edited, {
      ...record,
      amount: usd(12_34),
      baseAmount: usd(12_34),
      counterAmount: record.counterAmount ? usd(12_34) : null,
    }, record.type);
  }
});

test('creating: each form type stores the fields that type needs and no others', () => {
  const base = { accountId: 'bank', amountMajor: '10', categoryId: 'cat', occurredAt: '2026-03-10T12:00:00.000Z' };
  const cases: [Partial<TransactionEditInput>, Partial<TransactionRecord>][] = [
    [{ type: 'expense' }, { categoryId: 'cat', counterAccountId: null, counterAmount: null, fxRate: null }],
    // A destination left over from switching tabs must not be saved.
    [{ type: 'income', counterAccountId: 'savings' }, { categoryId: 'cat', counterAccountId: null, counterAmount: null }],
    [{ type: 'transfer', counterAccountId: 'savings' }, { categoryId: null, counterAmount: usd(1000), fxRate: null }],
    [{ type: 'transfer', counterAccountId: 'yen', counterAmountMajor: '1500' }, {
      counterAmount: { amountMinor: 1500, currency: 'JPY' }, fxRate: 150,
    }],
    [{ type: 'adjustment', amountMajor: '-10' }, { categoryId: null, amount: usd(-1000), baseAmount: usd(-1000) }],
  ];
  for (const [changes, expected] of cases) {
    const result = submit(undefined, { ...base, ...changes });
    assert.ok('patch' in result, JSON.stringify(result));
    for (const [key, value] of Object.entries(expected)) {
      assert.deepEqual(result.patch[key as keyof TransactionRecord], value, `${changes.type}: ${key}`);
    }
  }
});

test('multi-currency transfer: edits recompute the rate and never keep a stale destination', () => {
  const transfer = RECORDS[7]!;
  const both = saved(transfer, { amountMajor: '200', counterAmountMajor: '180' });
  assert.deepEqual([both.amount, both.counterAmount, both.fxRate], [usd(200_00), eur(180_00), 0.9]);

  const sameCurrency = saved(transfer, { counterAccountId: 'savings' });
  assert.deepEqual([sameCurrency.counterAmount, sameCurrency.fxRate], [usd(100_00), null]);

  const fromEuro = saved(
    transfer,
    { accountId: 'euro', counterAccountId: 'bank', amountMajor: '50', counterAmountMajor: '55' },
    { rates: [{ base: 'EUR', quote: 'USD', rate: 1.2 }] },
  );
  assert.deepEqual([fromEuro.amount, fromEuro.baseAmount, fromEuro.counterAmount], [eur(50_00), usd(60_00), usd(55_00)]);

  assert.deepEqual(submit(transfer, { amountMajor: '200', counterAmountMajor: '' }), {
    error: 'Please enter the destination amount (EUR) for this cross-currency transaction.',
  });
});

test('validation: a refused edit says why and changes nothing', () => {
  const cases: [Partial<TransactionEditInput>, RegExp][] = [
    [{ amountMajor: '' }, /amount/i],
    [{ amountMajor: 'abc' }, /valid number/],
    [{ amountMajor: '-5' }, /cannot be negative/],
    [{ occurredAt: '' }, /valid date/],
    [{ occurredAt: '2026-13-45T99:99' }, /valid date/],
    [{ counterAccountId: '' }, /destination account/],
    [{ counterAccountId: 'missing' }, /destination account/],
    [{ counterAccountId: 'bank' }, /must be different/],
    [{ counterAmountMajor: '-1' }, /Destination amount cannot be negative/],
    [{ counterAmountMajor: 'x' }, /^Destination amount: /],
  ];
  const transfer = RECORDS[7]!;
  const before = structuredClone(transfer);
  for (const [changes, message] of cases) {
    const result = submit(transfer, changes);
    assert.ok('error' in result, JSON.stringify(changes));
    assert.match(result.error, message, JSON.stringify(changes));
  }
  assert.deepEqual(transfer, before);
});

test('KNOWN ISSUE (medium): editing a note drops the seconds and rewrites a zone-less time', () =>
  knownIssue('the form only holds minutes and the builder always writes UTC', () => {
    for (const occurredAt of ['2026-03-10T12:34:56.789Z', '2026-03-10T12:34:56.789123']) {
      assert.equal(saved(richTx({ occurredAt }), { notes: 'edited' }).occurredAt, occurredAt);
    }
  }));

test('KNOWN ISSUE (high): editing a note relabels an amount recorded in another currency', async () => {
  // AccountsPage lets a cash account change currency while it has history.
  const cash = makeAccount({ id: 'cash', type: 'cash', openingBalances: [usd(100_00), eur(80_00)] });
  const spent = deepFreeze(makeTx({ id: 'tx', accountId: 'cash', amount: eur(25_00) }));
  const pockets = (tx: TransactionRecord) => cashCurrencyBalancesForAccount(cash, [tx]);
  assert.deepEqual(pockets(spent), [usd(100_00), eur(55_00)]);
  await knownIssue('the builder forces the amount into the account currency', () => {
    assert.deepEqual(pockets(saved(spent, { notes: 'edited' }, { accounts: [cash] })), pockets(spent));
  });
});

test('KNOWN ISSUE (medium): correcting a foreign cash amount leaves the cash pocket unchanged', async () => {
  const cash = makeAccount({ id: 'cash', type: 'cash', openingBalances: [usd(100_00), eur(80_00)] });
  const spent = deepFreeze(makeTx({
    id: 'tx', accountId: 'cash', amount: usd(12_00), originalAmount: eur(10_00), originalFxRate: 1.2,
  }));
  const pockets = (tx: TransactionRecord) => cashCurrencyBalancesForAccount(cash, [tx]);
  assert.deepEqual(pockets(spent), [usd(100_00), eur(70_00)]);
  await knownIssue('the builder updates amount but not originalAmount', () => {
    assert.notDeepEqual(pockets(saved(spent, { amountMajor: '24' }, { accounts: [cash] })), pockets(spent));
  });
});

test('KNOWN ISSUE (medium): a cross-currency transfer can arrive as zero', () =>
  knownIssue('Flutter refuses a destination of 0; the web accepts it and the money vanishes', () => {
    assert.ok('error' in submit(RECORDS[7]!, { counterAmountMajor: '0' }));
  }));

test('accounts: a patch touches one account and can never change its id or encrypted details', () => {
  const secret = { iv: 'synthetic-iv', data: 'synthetic-ciphertext' };
  const snapshot = deepFreeze(makeSnapshot({
    accounts: [
      makeAccount({ id: 'bank', encryptedDetails: secret, futureField: [1, 2], cardLast4: '4242' }),
      makeAccount({ id: 'other', encryptedDetails: secret }),
    ],
    transactions: [makeTx({ id: 'plan', accountId: 'bank', status: 'scheduled' })],
  }));
  const next = applyAccountPatch(snapshot, 'bank', { name: 'Renamed', id: 'stolen', encryptedDetails: null });
  assert.deepEqual(next, {
    ...snapshot,
    accounts: [{ ...snapshot.accounts[0], name: 'Renamed' }, snapshot.accounts[1]],
  });
  assert.deepEqual(applyAccountPatch(snapshot, 'missing', { name: 'x', isArchived: true }), snapshot);
});