import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { applyAccountPatch } from './accountPatch.ts';
import { decodeSnapshot, encodeSnapshot } from './ledgerCodec.ts';
import { accountBalanceMap } from './ledgerSelectors.ts';
import { buildTransactionPatch, transactionToFormValue } from './transactionEdit.ts';

test('PWA note edit preserves unrelated wallet dates, money, and opaque data', () => {
  const { snapshot: input, balances } = JSON.parse(readFileSync(
    new URL('../../../test/fixtures/wallet_codec_contract.json', import.meta.url),
    'utf8',
  ));
  const snapshot = decodeSnapshot(input);
  const transfer = snapshot.transactions.find((tx) => tx.id === 'foreign-transfer');
  const expense = snapshot.transactions.find((tx) => tx.id === 'expense');
  assert.ok(transfer, 'fixture must decode the existing transfer');
  assert.ok(expense, 'fixture must decode the editable expense');
  const edit = buildTransactionPatch({
    accounts: snapshot.accounts,
    baseCurrency: snapshot.preferences.baseCurrency,
    exchangeRates: [],
    existing: expense,
    input: {
      type: expense.type,
      status: expense.status,
      accountId: expense.accountId,
      categoryId: expense.categoryId ?? '',
      counterAccountId: '',
      amountMajor: '0.37',
      counterAmountMajor: '',
      currency: 'USD',
      occurredAt: expense.occurredAt,
      name: '',
      notes: 'Edited in the PWA',
      recurrenceFrequency: '',
    },
  });
  assert.ok('patch' in edit, 'the valid note edit must produce a patch');
  assert.equal(edit.notice, null);
  const roundTrip = decodeSnapshot(encodeSnapshot({
    ...snapshot,
    transactions: snapshot.transactions.map((tx) =>
      tx.id === expense.id ? { ...tx, ...edit.patch } : tx),
  }));
  const saved = encodeSnapshot(roundTrip);
  assert.deepEqual(saved.futureRootData, input.futureRootData);
  assert.deepEqual(
    roundTrip.accounts.find((account) => account.id === 'yen')?.encryptedDetails,
    input.accounts.find((account: { id: string }) => account.id === 'yen').encryptedDetails,
  );
  const savedTransfer = roundTrip.transactions.find((tx) => tx.id === transfer.id);
  assert.deepEqual(savedTransfer, transfer);
  assert.equal(savedTransfer?.occurredAt, '2024-02-29T23:59:59.125');
  assert.deepEqual(savedTransfer?.futureClientData, { kept: [0, 'future'] });
  const savedExpense = roundTrip.transactions.find((tx) => tx.id === expense.id);
  assert.equal(savedExpense?.notes, 'Edited in the PWA');
  assert.equal(savedExpense?.occurredAt, '2024-03-01T00:00:00.005Z');
  assert.deepEqual(Object.fromEntries(
    accountBalanceMap(roundTrip.accounts, roundTrip.transactions),
  ), balances);
});

test('data from a newer phone app survives decode, edits and encode', () => {
  // Fields this client does not model yet (budgets, goals, split lines,
  // tombstones...) must reach the cloud again exactly as they came.
  const split = [
    { id: 'line-1', categoryId: 'food', amount: { amountMinor: 700, currency: 'USD' }, note: 'lunch' },
    { id: 'line-2', categoryId: 'fun', amount: { amountMinor: 300, currency: 'USD' } },
  ];
  const stored = {
    syncSettings: { enabled: true, futureSync: 1 },
    preferences: { baseCurrency: 'USD', locale: 'en-US', budgetRollover: { mode: 'carry', months: [1, 2] } },
    accounts: [{
      id: 'bank', name: 'Bank', type: 'bank', currency: 'USD',
      openingBalance: { amountMinor: 100_00, currency: 'USD' },
      goalId: 'goal-1', statementRules: [{ day: 5, nested: { on: true } }],
    }],
    categories: [{ id: 'food', name: 'Food', kind: 'expense', budgetMinor: 250_00 }],
    transactions: [{
      id: 'tx', type: 'expense', status: 'cleared', accountId: 'bank', categoryId: 'food',
      amount: { amountMinor: 1000, currency: 'USD' }, baseAmount: { amountMinor: 1000, currency: 'USD' },
      occurredAt: '2026-03-10T12:00:00.000Z', notes: 'before',
      splitLines: split, reviewState: { by: 'phone', at: '2026-03-11T08:00:00.000Z' },
    }],
    captureCandidates: [{ id: 'cap', futureKey: [1] }],
    importBatches: [],
    exchangeRates: [{ base: 'EUR', quote: 'USD', rate: 1.1, source: 'phone' }],
    budgets: [{ id: 'budget-1', categoryId: 'food', limit: { amountMinor: 250_00, currency: 'USD' } }],
    goals: [{ id: 'goal-1', target: { amountMinor: 5000_00, currency: 'USD' } }],
    tombstones: { transactions: { gone: '2026-03-09T00:00:00.000Z' } },
    schemaVersion: 7,
  };
  const snapshot = decodeSnapshot(structuredClone(stored));
  const tx = snapshot.transactions[0]!;
  const edit = buildTransactionPatch({
    input: { ...transactionToFormValue(tx), notes: 'after' },
    existing: tx,
    accounts: snapshot.accounts,
    exchangeRates: [],
    baseCurrency: 'USD',
    transactions: snapshot.transactions,
  });
  assert.deepEqual(edit, { patch: { notes: 'after' }, notice: null });
  const edited = applyAccountPatch({
    ...snapshot,
    preferences: { ...snapshot.preferences, locale: 'en-GB' },
    transactions: [{ ...tx, ...edit.patch }],
  }, 'bank', { name: 'Main bank' });
  const saved = JSON.parse(JSON.stringify(encodeSnapshot(edited)));

  for (const key of ['budgets', 'goals', 'tombstones', 'schemaVersion', 'syncSettings', 'captureCandidates', 'exchangeRates']) {
    assert.deepEqual(saved[key], stored[key as keyof typeof stored], key);
  }
  assert.deepEqual(saved.preferences.budgetRollover, stored.preferences.budgetRollover);
  assert.equal(saved.preferences.locale, 'en-GB');
  const [account] = saved.accounts;
  assert.deepEqual([account.name, account.goalId, account.statementRules], ['Main bank', 'goal-1', stored.accounts[0]!.statementRules]);
  assert.equal(saved.categories[0].budgetMinor, 250_00);
  const [savedTx] = saved.transactions;
  assert.deepEqual(
    [savedTx.notes, savedTx.splitLines, savedTx.reviewState, savedTx.amount, savedTx.occurredAt],
    ['after', split, stored.transactions[0]!.reviewState, stored.transactions[0]!.amount, stored.transactions[0]!.occurredAt],
  );
  assert.deepEqual(decodeSnapshot(saved), decodeSnapshot(encodeSnapshot(decodeSnapshot(saved))), 'stable on re-save');
});
