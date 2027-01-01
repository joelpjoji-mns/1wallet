import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { decodeSnapshot, encodeSnapshot } from './ledgerCodec.ts';
import { accountBalanceMap } from './ledgerSelectors.ts';
import { buildTransactionPatch } from './transactionEdit.ts';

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
