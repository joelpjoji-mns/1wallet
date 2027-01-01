import { test } from "node:test";
import assert from "node:assert/strict";
import { gunzipSync } from "node:zlib";

import { executeToolCall, handleRestApiRequest } from "../lib/src/mcp-server.js";
import { SlidingWindowRateLimiter } from "../lib/src/mcp-tokens.js";
import {
  authFor,
  createRecordingGateway,
  richWalletJson,
  transaction,
} from "./support/rich-wallet.mjs";

const write = (gateway, name, args) => executeToolCall(gateway, authFor("write"), name, args);
const read = (gateway, name, args) => executeToolCall(gateway, authFor("read"), name, args);

async function succeed(gateway, name, args) {
  const { isError, payload } = await write(gateway, name, args);
  assert.equal(isError, undefined, `${name}: ${JSON.stringify(payload)}`);
  return payload;
}

async function refused(gateway, name, args, code) {
  const before = gateway.bytes();
  const { isError, payload } = await write(gateway, name, args);
  assert.equal(isError, true, `${name} accepted ${JSON.stringify(args)}`);
  if (code) assert.equal(payload.error, code);
  assert.equal(gateway.bytes(), before, `${name} changed the wallet`);
}

async function accounts(gateway) {
  const { payload } = await read(gateway, "list_accounts", { includeArchived: true });
  return Object.fromEntries(payload.accounts.map((a) => [a.id, a]));
}

const pocket = (account, currency) =>
  account.currencyBalances.find((b) => b.currency === currency)?.amountMinor ?? 0;

const storedJson = (gateway) =>
  JSON.parse(gunzipSync(Buffer.from(gateway.bytes(), "base64")).toString("utf8"));

test("split records keep balanced lines through metadata edits and reject incompatible writes", async () => {
  const wallet = richWalletJson();
  const record = wallet.transactions.find((t) => t.id === "food-1") ??
    wallet.transactions.find((t) => t.type === "expense");
  assert.ok(record);
  record.splits = [
    { categoryId: "food", amountMinor: 600 },
    { categoryId: "split-other", amountMinor: record.amount.amountMinor - 600 },
  ];
  wallet.categories.push({ id: "split-other", name: "Split other", kind: "expense" });
  const gateway = createRecordingGateway(wallet);
  await succeed(gateway, "update_transaction", { id: record.id, notes: "receipt checked" });
  assert.deepEqual(gateway.wallet().transactions.find((t) => t.id === record.id).splits, record.splits);
  const listed = await read(gateway, "list_transactions", { categoryId: "split-other" });
  assert.equal(listed.isError, undefined);
  const found = listed.payload.transactions.find((t) => t.id === record.id);
  assert.ok(found);
  assert.deepEqual(found.splits, [
    { ...record.splits[0], categoryName: wallet.categories.find((c) => c.id === "food").name },
    { ...record.splits[1], categoryName: "Split other" },
  ]);
  const invalidWallet = richWalletJson();
  invalidWallet.transactions[0].splits = [{ categoryId: "food", amountMinor: 0 }];
  const invalid = await read(createRecordingGateway(invalidWallet), "list_transactions", {});
  assert.equal(invalid.isError, true);
  assert.equal(invalid.payload.error, "invalid_split");
  await refused(gateway, "update_transaction", {
    id: record.id, amountMinor: record.amount.amountMinor + 100,
  }, "split_edit_requires_app");
  const other = wallet.transactions.find((t) => t.id !== record.id && t.type === "expense");
  assert.ok(other);
  await refused(gateway, "merge_transactions", {
    transactionIds: [record.id, other.id],
  }, "split_edit_requires_app");
});

test("MCP-01: a same-currency transfer cannot credit more than it debits", async () => {
  const gateway = createRecordingGateway();
  const args = { type: "transfer", accountId: "checking", counterAccountId: "savings", amountMinor: 500 };
  await refused(gateway, "create_transaction", { ...args, counterAmountMinor: 50_000 }, "counter_amount_mismatch");
  await refused(gateway, "update_transaction", { id: "move", counterAmountMinor: 50_000 }, "counter_amount_mismatch");
  const fx = await succeed(gateway, "create_transaction", {
    ...args,
    counterAccountId: "euro",
    amountMinor: 1_100,
    counterAmountMinor: 1_000,
  });
  const stored = gateway.wallet().transactions.find((t) => t.id === fx.transaction.id);
  assert.deepEqual(stored.counterAmount, { amountMinor: 1_000, currency: "EUR" });
});

test("MCP-02/03: date-only and space-separated dates keep the local wall clock", async () => {
  const gateway = createRecordingGateway();
  const base = { type: "expense", accountId: "checking", amountMinor: 100, categoryId: "food" };
  const dateOnly = await succeed(gateway, "create_transaction", { ...base, occurredAt: "2026-02-01" });
  assert.equal(dateOnly.transaction.occurredAt, "2026-02-01T00:00:00.000");
  const spaced = await succeed(gateway, "create_transaction", { ...base, occurredAt: "2026-01-05 10:00" });
  assert.equal(spaced.transaction.occurredAt, "2026-01-05T10:00");
});

test("MCP-04: transfers credit and keep a foreign cash pocket", async () => {
  const gateway = createRecordingGateway();
  const before = (await accounts(gateway)).cash;
  const { transaction: tx } = await succeed(gateway, "create_transaction", {
    type: "transfer",
    accountId: "checking",
    counterAccountId: "cash",
    amountMinor: 1_100,
    counterAmountMinor: 1_000,
    counterCurrency: "EUR",
  });
  assert.equal(pocket((await accounts(gateway)).cash, "EUR"), pocket(before, "EUR") + 1_000);
  await succeed(gateway, "update_transaction", { id: tx.id, amountMinor: 2_200, counterAmountMinor: 2_000 });
  const stored = gateway.wallet().transactions.find((t) => t.id === tx.id);
  assert.deepEqual(stored.counterAmount, { amountMinor: 2_000, currency: "EUR" });
  await refused(gateway, "create_transaction", {
    type: "transfer", accountId: "checking", counterAccountId: "savings", amountMinor: 100, counterCurrency: "EUR",
  }, "currency_mismatch");
});

function walletWithEuroCashSpend() {
  const wallet = richWalletJson();
  const euroSpend = (id) => transaction(id, {
    accountId: "cash",
    amount: { amountMinor: 1_100, currency: "USD" },
    baseAmount: { amountMinor: 1_100, currency: "USD" },
    originalAmount: { amountMinor: 1_000, currency: "EUR" },
    originalFxRate: 1.1,
  });
  wallet.transactions.push(euroSpend("m1"), euroSpend("m2"));
  wallet.transactions.push({ ...euroSpend("euro-plan"), status: "scheduled", recurrenceFrequency: "monthly", recurrenceInterval: 1, occurredAt: "2026-03-01T08:00:00.000" });
  return wallet;
}

test("MCP-05: merging and recording plans keep foreign cash pocket balances", async () => {
  const gateway = createRecordingGateway(walletWithEuroCashSpend());
  const eurBefore = pocket((await accounts(gateway)).cash, "EUR");
  await succeed(gateway, "merge_transactions", { transactionIds: ["m1", "m2"] });
  assert.equal(pocket((await accounts(gateway)).cash, "EUR"), eurBefore);
  await succeed(gateway, "record_planned_payment_occurrence", { planId: "euro-plan" });
  assert.equal(pocket((await accounts(gateway)).cash, "EUR"), eurBefore - 1_000);
});

test("MCP-06: a plan's externalRef does not swallow a new transaction", async () => {
  const wallet = richWalletJson();
  wallet.transactions.find((t) => t.id === "rent-plan").externalRef = "sms-1";
  const gateway = createRecordingGateway(wallet);
  const res = await succeed(gateway, "create_transaction", {
    type: "expense", accountId: "checking", amountMinor: 100, categoryId: "food", idempotencyKey: "sms-1",
  });
  assert.equal(res.duplicate, false);
  assert.equal(gateway.wallet().transactions.length, wallet.transactions.length + 1);
});

test("MCP-07: ordinary records and plans cannot swap statuses", async () => {
  const gateway = createRecordingGateway();
  for (const status of ["finished", "scheduled", "paused"]) {
    await refused(gateway, "update_transaction", { id: "pay", status }, "invalid_status_transition");
  }
  await refused(gateway, "update_transaction", { id: "rent-plan", status: "cleared" }, "invalid_status_transition");
});

test("MCP-08: unsupported currencies are refused", async () => {
  const gateway = createRecordingGateway();
  await refused(gateway, "create_account", { name: "Fake", type: "bank", currency: "ZZZ" }, "invalid_currency");
  await refused(gateway, "create_transaction", {
    type: "expense", accountId: "cash", amountMinor: 100, categoryId: "food", currency: "QQQ",
  }, "invalid_currency");
});

test("MCP-09: a date-only recurrenceEndDate includes its whole day", async () => {
  const wallet = richWalletJson();
  Object.assign(wallet.transactions.find((t) => t.id === "rent-plan"), {
    occurredAt: "2026-05-30T08:00:00.000",
    recurrenceFrequency: "monthly",
    recurrenceDaysOfMonth: null,
    recurrenceEndDate: "2026-06-30T00:00:00.000",
  });
  const gateway = createRecordingGateway(wallet);
  const { plan } = await succeed(gateway, "record_planned_payment_occurrence", { planId: "rent-plan" });
  assert.equal(plan.status, "scheduled");
  assert.equal(plan.occurredAt.slice(0, 10), "2026-06-30");
});

test("MCP-10: a notes-only update leaves fxRate untouched", async () => {
  const wallet = richWalletJson();
  wallet.transactions.find((t) => t.id === "fx-move").fxRate = 0.9091234;
  wallet.transactions.find((t) => t.id === "move").fxRate = 1;
  const gateway = createRecordingGateway(wallet);
  for (const [id, rate] of [["fx-move", 0.9091234], ["move", 1]]) {
    await succeed(gateway, "update_transaction", { id, notes: "checked" });
    assert.equal(gateway.wallet().transactions.find((t) => t.id === id).fxRate, rate);
  }
});

test("MCP-11: one unreadable record is skipped, reported and preserved", async () => {
  const wallet = richWalletJson();
  wallet.transactions.push(transaction("broken", { amount: { amountMinor: 12.5, currency: "USD" } }));
  const gateway = createRecordingGateway(wallet);
  const { isError, payload } = await read(gateway, "list_transactions", {});
  assert.equal(isError, undefined);
  assert.deepEqual(payload.skippedRecords, [{ collection: "transactions", id: "broken", reason: "invalid_money" }]);
  await succeed(gateway, "create_transaction", { type: "expense", accountId: "checking", amountMinor: 1, categoryId: "food" });
  const raw = storedJson(gateway).transactions.find((t) => t.id === "broken");
  assert.equal(raw.amount.amountMinor, 12.5);
});

test("MCP-12: balances past the safe integer range are an error, not a wrong number", async () => {
  const wallet = richWalletJson();
  wallet.accounts.find((a) => a.id === "checking").openingBalance.amountMinor = Number.MAX_SAFE_INTEGER;
  const { isError, payload } = await read(createRecordingGateway(wallet), "list_accounts", {});
  assert.equal(isError, true);
  assert.equal(payload.error, "balance_overflow");
});

test("MCP-13: filling the limiter with new keys never unblocks a blocked key", () => {
  const limiter = new SlidingWindowRateLimiter({ windowMs: 60_000, maxRequests: 2, maxBuckets: 3 });
  limiter.consume("attacker", 2, 1_000);
  for (let i = 0; i < 10; i++) limiter.consume(`new-${i}`, 1, 1_000);
  assert.throws(() => limiter.consume("attacker", 1, 1_000), { code: "rate_limited" });
});

test("MCP-14: list_transactions hides plans and void records unless asked", async () => {
  const gateway = createRecordingGateway();
  const ids = async (args) => (await read(gateway, "list_transactions", args)).payload.transactions.map((t) => t.id);
  const hidden = ["voided", "rent-plan", "loan-plan"];
  for (const id of hidden) assert.ok(!(await ids({})).includes(id), id);
  for (const id of hidden) assert.ok((await ids({ includeInactive: true })).includes(id), id);
  assert.deepEqual(await ids({ status: "void" }), ["voided"]);
});

test("MCP-15: a paused plan cannot be recorded", async () => {
  const wallet = richWalletJson();
  wallet.transactions.find((t) => t.id === "rent-plan").status = "paused";
  await refused(createRecordingGateway(wallet), "record_planned_payment_occurrence", { planId: "rent-plan" }, "plan_paused");
});

test("MCP-16: REST maps a missing backup to 404 and deletion in progress to 409", async () => {
  const gatewayThrowing = (code) => ({
    readWallet: async () => ({ hasCloudBackup: false, snapshot: null, meta: {} }),
    mutateWallet: async () => {
      const { WalletValidationError } = await import("../lib/src/wallet-snapshot.js");
      throw new WalletValidationError(code, code);
    },
  });
  for (const [code, status] of [["no_cloud_backup", 404], ["account_deletion_in_progress", 409]]) {
    const res = await handleRestApiRequest(
      { method: "POST", path: "/v1/transactions", query: {}, body: { type: "expense", accountId: "checking", amountMinor: 1, categoryId: "food" } },
      gatewayThrowing(code),
      authFor("write"),
    );
    assert.equal(res.status, status, code);
  }
});

test("PRIV-8: capture candidates never return the raw message text", async () => {
  const { payload } = await read(createRecordingGateway(), "list_capture_candidates", { status: "all" });
  const capA = payload.captureCandidates.find((c) => c.id === "cap-a");
  assert.equal(capA.hasRawText, true);
  assert.ok(!JSON.stringify(payload).includes("Paid 12.50"));
});

test("unknown top-level keys and record fields from newer apps survive writes", async () => {
  const wallet = richWalletJson();
  wallet.budgets = [{ id: "b1", limit: { amountMinor: 5_000, currency: "USD" } }];
  wallet.goals = [{ id: "g1", target: { amountMinor: 90_000, currency: "USD" } }];
  wallet.tombstones = { transactions: ["gone-1"] };
  Object.assign(wallet.transactions.find((t) => t.id === "pay"), {
    splitLines: [{ categoryId: "salary", amount: { amountMinor: 300_000, currency: "USD" } }],
    amount: { amountMinor: 300_000, currency: "USD", futureMoneyField: "kept" },
  });
  const gateway = createRecordingGateway(wallet);
  await succeed(gateway, "create_transaction", { type: "expense", accountId: "checking", amountMinor: 1, categoryId: "food" });
  await succeed(gateway, "update_transaction", { id: "pay", notes: "checked", amountMinor: 310_000 });
  const stored = storedJson(gateway);
  assert.deepEqual(stored.budgets, wallet.budgets);
  assert.deepEqual(stored.goals, wallet.goals);
  assert.deepEqual(stored.tombstones, wallet.tombstones);
  const pay = stored.transactions.find((t) => t.id === "pay");
  assert.deepEqual(pay.splitLines, wallet.transactions.find((t) => t.id === "pay").splitLines);
  assert.equal(pay.amount.futureMoneyField, "kept");
});

test("CORE-08: a manual rate beats a newer fetched rate in either direction", async () => {
  const { convertMoneyMinor, decodeSnapshot } = await import("../lib/src/wallet-snapshot.js");
  const eur = { amountMinor: 1_000, currency: "EUR" };
  const fetched = { provider: "frankfurter", updatedAt: "2026-06-01T00:00:00.000Z" };
  for (const extra of [
    { base: "USD", quote: "EUR", rate: 0.5, ...fetched },
    { base: "EUR", quote: "USD", rate: 2, ...fetched },
  ]) {
    const wallet = richWalletJson();
    wallet.exchangeRates.push(extra);
    assert.equal(convertMoneyMinor(decodeSnapshot(wallet), eur, "USD").amountMinor, 1_100);
  }
});