import { test } from "node:test";
import assert from "node:assert/strict";

import { executeToolCall, handleRestApiRequest } from "../lib/src/mcp-server.js";
import { knownIssue } from "./support/known-issue.mjs";
import {
  authFor,
  createRecordingGateway,
  richWalletJson,
  transaction,
} from "./support/rich-wallet.mjs";

const COUNT = 437;

// Timestamps repeat on purpose so paging must keep a stable order within a tie.
function largeWallet() {
  const wallet = richWalletJson();
  wallet.transactions = Array.from({ length: COUNT }, (_, i) =>
    transaction(`row-${String(i).padStart(3, "0")}`, {
      type: i % 5 === 0 ? "income" : "expense",
      categoryId: i % 5 === 0 ? "salary" : i % 2 === 0 ? "food" : "cafes",
      status: i % 7 === 0 ? "pending" : "cleared",
      accountId: i % 3 === 0 ? "savings" : "checking",
      amount: { amountMinor: (i * 37) % 1000 + 1, currency: "USD" },
      occurredAt: new Date(Date.UTC(2026, 0, 1 + ((i * 11) % 60), 12)).toISOString(),
      name: i % 4 === 0 ? `Coffee ${i}` : `Shop ${i}`,
    }),
  );
  wallet.captureCandidates = Array.from({ length: 230 }, (_, i) => ({
    id: `cap-${i}`,
    status: i % 2 === 0 ? "pending" : "rejected",
  }));
  return wallet;
}

const gateway = createRecordingGateway(largeWallet());
const call = async (name, args) => executeToolCall(gateway, authFor("read"), name, args);
const list = async (args) => {
  const { isError, payload } = await call("list_transactions", args);
  assert.equal(isError, undefined, JSON.stringify(payload));
  return payload;
};

test("transaction pages cover every record once, newest first, at any page size", async () => {
  for (const limit of [7, 50, 200]) {
    const rows = [];
    for (let offset = 0; offset < COUNT; offset += limit) {
      const page = await list({ limit, offset });
      assert.equal(page.totalMatches, COUNT);
      assert.equal(page.limit, limit);
      assert.equal(page.offset, offset);
      assert.equal(page.transactions.length, Math.min(limit, COUNT - offset));
      rows.push(...page.transactions);
    }
    assert.equal(new Set(rows.map((row) => row.id)).size, COUNT, `limit ${limit} repeated or skipped rows`);
    for (let i = 1; i < rows.length; i++) {
      assert.ok(rows[i - 1].occurredAt >= rows[i].occurredAt, `limit ${limit} unordered at ${i}`);
    }
  }
});

test("paging defaults to 50 and an offset past the end is an empty page, not an error", async () => {
  assert.equal((await list({})).transactions.length, 50);
  for (const offset of [COUNT, COUNT + 1, Number.MAX_SAFE_INTEGER]) {
    const page = await list({ offset });
    assert.deepEqual(page.transactions, []);
    assert.equal(page.totalMatches, COUNT);
  }
});

test("out-of-range and non-integer limits are refused on tools and REST", async () => {
  const bad = [-1, 1.5, "5", 2 ** 53, Number.NaN, null];
  const cases = [
    ["list_transactions", {}, "limit", [0, 201]],
    ["list_transactions", {}, "offset", []],
    ["get_account_balance", { accountId: "checking" }, "recentLimit", [51]],
    ["get_wallet_summary", {}, "days", [0, 366]],
    ["list_capture_candidates", {}, "limit", [0, 201]],
    ["check_transaction_exists", { accountId: "checking", amountMinor: 1, occurredAt: "2026-01-01" }, "windowHours", [0, 721]],
  ];
  for (const [name, args, field, extra] of cases) {
    for (const value of [...bad, ...extra]) {
      const { isError, payload } = await call(name, { ...args, [field]: value });
      assert.equal(isError, true, `${name} accepted ${field}=${value}`);
      assert.equal(payload.error, "invalid_number", `${name} ${field}=${value}`);
    }
  }
  for (const query of [{ limit: "0" }, { limit: "201" }, { offset: "-1" }, { limit: "1e2" }, { limit: ["5", "6"] }]) {
    const { status } = await handleRestApiRequest(
      { method: "GET", path: "/v1/transactions", query, body: undefined },
      gateway,
      authFor("read"),
    );
    assert.equal(status, 400, JSON.stringify(query));
  }
});

test("limit edges are accepted", async () => {
  assert.equal((await list({ limit: 1 })).transactions.length, 1);
  assert.equal((await list({ limit: 200 })).transactions.length, 200);
  for (const [recentLimit, expected] of [[0, 0], [50, 50]]) {
    const { payload } = await call("get_account_balance", { accountId: "checking", recentLimit });
    assert.equal(payload.recentTransactions.length, expected);
  }
  for (const [args, expected] of [
    [{}, 50],
    [{ limit: 200 }, 115],
    [{ status: "all", limit: 200 }, 200],
    [{ status: "approved" }, 0],
  ]) {
    const { payload } = await call("list_capture_candidates", args);
    assert.equal(payload.captureCandidates.length, expected, JSON.stringify(args));
    assert.equal(payload.count, expected);
  }
});

test("filters and their combinations match an independent selection", async () => {
  const rows = gateway.wallet().transactions;
  const cases = [
    [{ accountId: "savings" }, (r) => r.accountId === "savings"],
    [{ categoryId: "cafes" }, (r) => r.categoryId === "cafes"],
    [{ type: "income" }, (r) => r.type === "income"],
    [{ status: "pending" }, (r) => r.status === "pending"],
    [{ search: "  COFFEE " }, (r) => r.name.startsWith("Coffee")],
    [{ minAmountMinor: 100, maxAmountMinor: 200 }, (r) => r.amount.amountMinor >= 100 && r.amount.amountMinor <= 200],
    [{ minAmountMinor: 200, maxAmountMinor: 100 }, () => false],
    [{ startDate: "2026-01-10T12:00:00Z" }, (r) => r.occurredAt >= "2026-01-10T12:00:00.000Z"],
    [{ endDate: "2026-01-10T12:00:00Z" }, (r) => r.occurredAt <= "2026-01-10T12:00:00.000Z"],
    [{ startDate: "2026-02-01T00:00:00Z", endDate: "2026-01-01T00:00:00Z" }, () => false],
    [
      { accountId: "checking", type: "expense", status: "cleared", search: "shop", minAmountMinor: 500 },
      (r) => r.accountId === "checking" && r.type === "expense" && r.status === "cleared" &&
        r.name.startsWith("Shop") && r.amount.amountMinor >= 500,
    ],
    [{ accountId: "nope" }, () => false],
  ];
  for (const [args, keep] of cases) {
    const page = await list({ ...args, limit: 200 });
    const expected = rows.filter(keep).map((row) => row.id).sort();
    assert.equal(page.totalMatches, expected.length, JSON.stringify(args));
    const returned = page.transactions.map((row) => row.id);
    if (expected.length <= 200) assert.deepEqual(returned.sort(), expected, JSON.stringify(args));
  }
});

knownIssue(
  "a date-only endDate includes that whole day",
  "the schema calls endDate inclusive, but mcp-server.ts parseStrictOptionalDateMs reads it as midnight, so the day itself is dropped",
  async () => {
    const day = "2026-01-10";
    const expected = gateway.wallet().transactions.filter((row) => row.occurredAt.startsWith(day));
    assert.ok(expected.length > 0);
    const page = await list({ startDate: day, endDate: day, limit: 200 });
    assert.equal(page.totalMatches, expected.length);
  },
);

knownIssue(
  "check_transaction_exists finds a record on a date-only endDate",
  "same cause; callers use this tool to avoid duplicate entries, so a false negative invites a duplicate",
  async () => {
    const row = gateway.wallet().transactions.find((tx) => tx.status === "cleared");
    const day = row.occurredAt.slice(0, 10);
    const { payload } = await call("check_transaction_exists", {
      accountId: row.accountId,
      amountMinor: row.amount.amountMinor,
      startDate: day,
      endDate: day,
    });
    assert.equal(payload.exists, true);
  },
);

knownIssue(
  "GET /v1/transactions honours or refuses amount filters",
  "mcp-server.ts drops minAmountMinor and maxAmountMinor, which list_transactions supports, and returns unfiltered rows",
  async () => {
    const { status, body } = await handleRestApiRequest(
      { method: "GET", path: "/v1/transactions", query: { minAmountMinor: "999999" }, body: undefined },
      gateway,
      authFor("read"),
    );
    assert.ok(status === 400 || body.totalMatches === 0, `returned ${body.totalMatches} rows`);
  },
);
