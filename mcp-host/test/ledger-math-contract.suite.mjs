import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import {
  accountBalanceMap,
  cashCurrencyBalancesForAccount,
  computeNetWorth,
  decodeSnapshot,
  minorUnitsForCurrency,
} from "../lib/src/wallet-snapshot.js";

const contract = JSON.parse(readFileSync(
  new URL("../../test/fixtures/ledger_math_contract.json", import.meta.url),
  "utf8",
));

test("shared contract: currency minor units", () => {
  assert.deepEqual(
    Object.fromEntries(
      Object.keys(contract.minorUnits).map((code) => [code, minorUnitsForCurrency(code)]),
    ),
    contract.minorUnits,
  );
});

function verify(wallet) {
  const snapshot = decodeSnapshot({
    ...wallet.snapshot,
    transactions: wallet.snapshot.transactions.map((row) => ({
      status: "cleared",
      source: "manual",
      occurredAt: "2026-01-05T12:00:00.000Z",
      baseAmount: row.amount,
      ...row,
    })),
  });
  assert.deepEqual(Object.fromEntries(accountBalanceMap(snapshot)), wallet.balances, wallet.why);
  for (const [id, expected] of Object.entries(wallet.cashPockets ?? {})) {
    const account = snapshot.accounts.find((a) => a.id === id);
    assert.deepEqual(
      Object.fromEntries(
        cashCurrencyBalancesForAccount(snapshot, account)
          .filter((pocket) => pocket.amountMinor !== 0)
          .map((pocket) => [pocket.currency, pocket.amountMinor]),
      ),
      expected,
      `Cash pockets of ${id}`,
    );
  }
  const worth = computeNetWorth(snapshot);
  assert.deepEqual(
    {
      total: worth.total.amountMinor,
      assets: worth.assets.amountMinor,
      liabilities: worth.liabilities.amountMinor,
      currency: worth.total.currency,
    },
    wallet.netWorth,
    "Net worth",
  );
}

for (const wallet of contract.wallets) {
  const issue = wallet.knownIssues?.mcp;
  test(`shared contract: ${wallet.name}`, () => {
    if (!issue) {
      verify(wallet);
      return;
    }
    assert.throws(
      () => verify(wallet),
      assert.AssertionError,
      `Known issue appears fixed: ${issue} Remove the mcp entry from ledger_math_contract.json.`,
    );
  });
}
