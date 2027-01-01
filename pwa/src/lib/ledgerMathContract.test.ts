import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { decodeSnapshot } from './ledgerCodec.ts';
import { accountBalanceMap, cashCurrencyBalancesForAccount } from './ledgerSelectors.ts';
import { convertMinor, majorToMinor, minorUnitsForCurrency } from './money.ts';

interface ContractMoney { amountMinor: number; currency: string }
interface ContractWallet {
  name: string;
  why: string;
  knownIssues?: { pwa?: string };
  snapshot: Record<string, unknown> & { transactions: Array<Record<string, unknown>> };
  balances: Record<string, ContractMoney>;
  cashPockets?: Record<string, Record<string, number>>;
  netWorth: { total: number; assets: number; liabilities: number; currency: string };
}

const contract: {
  minorUnits: Record<string, number>;
  amountParsing: Array<{ input: string; currency: string; minor: number | null }>;
  wallets: ContractWallet[];
} = JSON.parse(readFileSync(
  new URL('../../../test/fixtures/ledger_math_contract.json', import.meta.url),
  'utf8',
));

test('shared contract: currency minor units', () => {
  assert.deepEqual(
    Object.fromEntries(
      Object.keys(contract.minorUnits).map((code) => [code, minorUnitsForCurrency(code)]),
    ),
    contract.minorUnits,
  );
});

test('shared contract: typed amounts become exact minor units', () => {
  const wrong: string[] = [];
  for (const { input, currency, minor } of contract.amountParsing) {
    const parsed = majorToMinor(input, currency);
    const actual = 'amountMinor' in parsed ? parsed.amountMinor : null;
    if (actual !== minor) wrong.push(`"${input}" ${currency}: expected ${minor}, got ${actual}`);
  }
  assert.deepEqual(wrong, []);
});

function verify(wallet: ContractWallet) {
  const snapshot = decodeSnapshot({
    ...wallet.snapshot,
    transactions: wallet.snapshot.transactions.map((row) => ({
      status: 'cleared',
      source: 'manual',
      occurredAt: '2026-01-05T12:00:00.000Z',
      baseAmount: row.amount,
      ...row,
    })),
  });
  const { baseCurrency } = snapshot.preferences;
  const balances = accountBalanceMap(
    snapshot.accounts,
    snapshot.transactions,
    snapshot.exchangeRates,
    baseCurrency,
  );
  assert.deepEqual(Object.fromEntries(balances), wallet.balances, wallet.why);

  for (const [id, expected] of Object.entries(wallet.cashPockets ?? {})) {
    const account = snapshot.accounts.find((a) => a.id === id);
    assert.ok(account, id);
    assert.deepEqual(
      Object.fromEntries(
        cashCurrencyBalancesForAccount(account, snapshot.transactions)
          .filter((pocket) => pocket.amountMinor !== 0)
          .map((pocket) => [pocket.currency, pocket.amountMinor]),
      ),
      expected,
      `Cash pockets of ${id}`,
    );
  }

  const { currency } = wallet.netWorth;
  let assets = 0;
  let liabilities = 0;
  for (const account of snapshot.accounts) {
    if (account.isArchived || account.isDeleted || !account.includeInNetWorth) continue;
    const balance = balances.get(account.id)!;
    const converted = convertMinor(
      balance.amountMinor,
      balance.currency,
      currency,
      snapshot.exchangeRates,
      baseCurrency,
    );
    if (converted === null) continue;
    if (converted < 0) liabilities += converted;
    else assets += converted;
  }
  assert.deepEqual(
    { total: assets + liabilities, assets, liabilities, currency },
    wallet.netWorth,
    'Net worth',
  );
}

for (const wallet of contract.wallets) {
  const issue = wallet.knownIssues?.pwa;
  test(`shared contract: ${wallet.name}`, () => {
    if (!issue) {
      verify(wallet);
      return;
    }
    assert.throws(
      () => verify(wallet),
      assert.AssertionError,
      `Known issue appears fixed: ${issue} Remove the pwa entry from ledger_math_contract.json.`,
    );
  });
}
