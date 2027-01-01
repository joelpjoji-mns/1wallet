import { test } from "node:test";
import assert from "node:assert/strict";

import { FirestoreWalletGateway } from "../lib/src/mcp-firestore.js";
import { MCP_TOOLS, executeToolCall, handleRestApiRequest } from "../lib/src/mcp-server.js";
import {
  WalletSyncConflictError,
  decodeChunkedSnapshot,
  decodeSnapshot,
  encodeChunkedSnapshot,
} from "../lib/src/wallet-snapshot.js";
import { knownIssue } from "./support/known-issue.mjs";
import {
  WRITE_TOOL_CASES,
  authFor,
  createRecordingGateway,
  diffWallets,
  expectedDiff,
  richWalletJson,
  transaction,
} from "./support/rich-wallet.mjs";

const write = (gateway, name, args) => executeToolCall(gateway, authFor("write"), name, args);

async function succeed(gateway, name, args) {
  const { isError, payload } = await write(gateway, name, args);
  assert.equal(isError, undefined, `${name} ${JSON.stringify(args)}: ${JSON.stringify(payload)}`);
  return payload;
}

async function balances(gateway) {
  const { payload } = await executeToolCall(gateway, authFor("read"), "list_accounts", {
    includeArchived: true,
    includeDeleted: true,
  });
  return Object.fromEntries(payload.accounts.map((a) => [a.id, a.balanceMinor]));
}

// Worked out by hand from richWalletJson: opening balances plus cleared records.
const STARTING_BALANCES = {
  checking: 1_245_000,
  savings: 290_000,
  euro: 88_500,
  yen: 48_800,
  card: -30_000,
  cash: 25_500,
  loan: -600_000,
  lent: 40_000,
  archived: 0,
  deleted: 0,
};

test("rich wallet balances match hand-computed values", async () => {
  assert.deepEqual(await balances(createRecordingGateway()), STARTING_BALANCES);
});

// Saving may add defaults to nested objects but must never drop or alter what was there.
function assertKept(stored, original, path) {
  if (original === null || typeof original !== "object") {
    assert.deepEqual(stored, original, path);
    return;
  }
  if (Array.isArray(original)) assert.equal(stored?.length, original.length, path);
  for (const [key, value] of Object.entries(original)) {
    assertKept(stored?.[key], value, `${path}.${key}`);
  }
}

for (const [name, { args, diff }] of Object.entries(WRITE_TOOL_CASES)) {
  test(`${name} changes only its target records`, async () => {
    const gateway = createRecordingGateway();
    const before = gateway.wallet();
    await succeed(gateway, name, args);
    const after = gateway.wallet();
    assert.deepEqual(diffWallets(before, after), expectedDiff(diff));

    // Compare with the raw input too, so a lossy codec cannot hide behind itself.
    for (const collection of ["accounts", "categories", "transactions", "captureCandidates", "importBatches"]) {
      for (const original of richWalletJson()[collection]) {
        const stored = after[collection].find((row) => row.id === original.id);
        if (!stored) continue;
        const changed = diff.changed?.[`${collection}/${original.id}`] ?? [];
        for (const [field, value] of Object.entries(original)) {
          if (!changed.includes(field)) {
            assertKept(stored[field], value, `${collection}/${original.id}.${field}`);
          }
        }
      }
    }
  });
}

const expense = WRITE_TOOL_CASES.create_transaction.args;
const transfer = { type: "transfer", accountId: "checking", counterAccountId: "savings", amountMinor: 100 };

// Checks that span the wallet, beyond the per-field schema checks in mcp-authorization.
const REJECTED_WRITES = [
  ["create_transaction", { ...expense, accountId: "archived" }, "account_archived"],
  ["create_transaction", { ...expense, accountId: "deleted" }, "account_not_found"],
  ["create_transaction", { ...expense, categoryId: "retired" }, "category_archived"],
  ["create_transaction", { ...transfer, counterAccountId: "checking" }, "same_account_transfer"],
  ["create_transaction", { ...transfer, counterAccountId: "deleted" }, "counter_account_not_found"],
  ["create_transactions", { atomic: true, items: [expense, { ...expense, accountId: "nope" }] }, "account_not_found"],
  ["dismiss_capture_candidates", { candidateIds: [] }, "invalid_candidate_ids"],
  ["record_planned_payment_occurrence", { planId: "utc" }, "not_a_planned_payment"],
  ["update_transaction", { id: "utc", accountId: "euro" }, "currency_mismatch"],
  ["update_transaction", { id: "voided", status: "cleared" }, "invalid_status_transition"],
  ["update_transaction", { id: "utc", name: "ok", tags: ["x".repeat(41)] }, "invalid_tags"],
  ["delete_transaction", { id: "missing" }, "transaction_not_found"],
  ["merge_transactions", { transactionIds: ["utc", "voided"] }, "merge_status_not_allowed"],
  ["merge_transactions", { transactionIds: ["utc", "euro-lunch"] }, "merge_account_mismatch"],
  ["create_planned_payment", { ...WRITE_TOOL_CASES.create_planned_payment.args, recurrenceInterval: 0 }, "invalid_amount"],
  ["record_loan_repayment", { loanAccountId: "loan", sourceAccountId: "loan", amountMinor: 1 }, "same_account_repayment"],
  ["create_account", { name: " ", type: "bank" }, "invalid_name"],
  ["update_account", { id: "deleted", name: "Back" }, "account_not_found"],
];

test("a rejected write leaves the stored wallet byte-for-byte unchanged", async () => {
  const covered = new Set(REJECTED_WRITES.map(([name]) => name));
  assert.deepEqual(Object.keys(WRITE_TOOL_CASES).filter((name) => !covered.has(name)), []);
  for (const [name, args, code] of REJECTED_WRITES) {
    const gateway = createRecordingGateway();
    const before = gateway.bytes();
    const { isError, payload } = await write(gateway, name, args);
    assert.equal(isError, true, `${name} ${JSON.stringify(args)} was accepted`);
    assert.equal(payload.error, code, `${name} ${JSON.stringify(args)}`);
    assert.equal(gateway.saves, 0, name);
    assert.equal(gateway.bytes(), before, name);
  }
});

test("money arguments must be safe integers on every write tool", async () => {
  let checked = 0;
  for (const { name, inputSchema } of MCP_TOOLS.filter((tool) => tool.scope === "write")) {
    for (const field of Object.keys(inputSchema.properties).filter((key) => key.endsWith("Minor"))) {
      for (const value of [1.5, "100", 2 ** 53, -(2 ** 53), Number.POSITIVE_INFINITY, true]) {
        const gateway = createRecordingGateway();
        const before = gateway.bytes();
        const base = field === "counterAmountMinor" && name === "create_transaction"
          ? transfer
          : WRITE_TOOL_CASES[name].args;
        const { isError } = await write(gateway, name, { ...base, [field]: value });
        assert.equal(isError, true, `${name} accepted ${field}=${value}`);
        assert.equal(gateway.bytes(), before, `${name} ${field}=${value}`);
        checked += 1;
      }
    }
  }
  assert.ok(checked >= 48, `only ${checked} combinations checked`);
});

test("the largest safe amount is stored exactly and merges past it are refused", async () => {
  const gateway = createRecordingGateway();
  const { transaction: big } = await succeed(gateway, "create_transaction", {
    ...expense,
    accountId: "savings",
    amountMinor: Number.MAX_SAFE_INTEGER,
  });
  const { transaction: one } = await succeed(gateway, "create_transaction", {
    ...expense,
    accountId: "savings",
    amountMinor: 1,
  });
  assert.equal(big.amountMinor, Number.MAX_SAFE_INTEGER);
  const before = gateway.bytes();
  const { payload } = await write(gateway, "merge_transactions", { transactionIds: [big.id, one.id] });
  assert.equal(payload.error, "amount_overflow");
  assert.equal(gateway.bytes(), before);
});

test("money that moves between accounts is conserved", async () => {
  const cases = [
    ["create_transaction", transfer, { checking: -100, savings: 100 }],
    ["create_transaction", { ...transfer, type: "card_payment", counterAccountId: "card" }, { checking: -100, card: 100 }],
    ["record_loan_repayment", { loanAccountId: "loan", amountMinor: 250 }, { checking: -250, loan: 250 }],
    ["record_loan_repayment", { loanAccountId: "lent", amountMinor: 250 }, { lent: -250, checking: 250 }],
    ["record_planned_payment_occurrence", { planId: "loan-plan" }, { checking: -25_000, loan: 25_000 }],
    // Cross-currency legs use the given destination amount, not a recomputed one.
    ["create_transaction", { ...transfer, counterAccountId: "euro", counterAmountMinor: 77 }, { checking: -100, euro: 77 }],
    // 1.10 USD per EUR: 11.00 USD arrives as 10.00 EUR.
    ["create_transaction", { ...transfer, counterAccountId: "euro", amountMinor: 1_100 }, { checking: -1_100, euro: 1_000 }],
    // JPY has no minor unit: 2.00 USD at 150 is 300 yen.
    ["create_transaction", { ...transfer, counterAccountId: "yen", amountMinor: 200 }, { checking: -200, yen: 300 }],
    ["update_transaction", { id: "move", amountMinor: 50_000 }, { checking: -10_000, savings: 10_000 }],
    ["update_transaction", { id: "move", counterAccountId: "card" }, { savings: -40_000, card: 40_000 }],
    ["delete_transaction", { id: "move" }, { checking: 40_000, savings: -40_000 }],
    ["merge_transactions", { transactionIds: ["zoneless", "utc"] }, {}],
    ["merge_transactions", { transactionIds: ["pay", "utc"], categoryId: "salary" }, {}],
    ["create_planned_payment", WRITE_TOOL_CASES.create_planned_payment.args, {}],
  ];
  for (const [name, args, delta] of cases) {
    const gateway = createRecordingGateway();
    await succeed(gateway, name, args);
    const expected = { ...STARTING_BALANCES };
    for (const [id, change] of Object.entries(delta)) expected[id] += change;
    assert.deepEqual(await balances(gateway), expected, `${name} ${JSON.stringify(args)}`);
  }
});

function mulberry32(seed) {
  let state = seed;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

test("property: random writes keep balances equal to an independent ledger model", async () => {
  for (const seed of [1, 7, 42, 1337, 20260110]) {
    const random = mulberry32(seed);
    const pick = (items) => items[Math.floor(random() * items.length)];
    const money = () => 1 + Math.floor(random() * 90_000);
    const gateway = createRecordingGateway();
    const untouched = gateway.wallet();
    const model = new Map();
    const log = [];

    const modelBalances = () => {
      const expected = { ...STARTING_BALANCES };
      for (const row of model.values()) {
        if (row.type === "expense") expected[row.accountId] -= row.amountMinor;
        else expected[row.accountId] += row.type === "transfer" ? -row.amountMinor : row.amountMinor;
        if (row.type === "transfer") expected[row.counterAccountId] += row.amountMinor;
      }
      return expected;
    };

    const steps = {
      async create() {
        const type = pick(["expense", "income", "transfer", "adjustment"]);
        const accountId = pick(["checking", "savings", "card"]);
        const args = {
          type,
          accountId,
          amountMinor: type === "adjustment" && random() < 0.5 ? -money() : money(),
          ...(type === "expense" ? { categoryId: "food" } : {}),
          ...(type === "income" ? { categoryId: "salary" } : {}),
          ...(type === "transfer"
            ? { counterAccountId: pick(["checking", "savings", "card"].filter((id) => id !== accountId)) }
            : {}),
        };
        log.push(["create", args]);
        const { transaction: created } = await succeed(gateway, "create_transaction", args);
        model.set(created.id, args);
      },
      async update() {
        const [id, row] = pick([...model]);
        const amountMinor = money();
        log.push(["update", id, amountMinor]);
        await succeed(gateway, "update_transaction", { id, amountMinor });
        model.set(id, { ...row, amountMinor });
      },
      async delete() {
        const id = pick([...model.keys()]);
        log.push(["delete", id]);
        await succeed(gateway, "delete_transaction", { id });
        model.delete(id);
      },
      async merge() {
        const accountId = pick(["checking", "savings", "card"]);
        const rows = [...model]
          .filter(([, row]) => row.accountId === accountId && row.type !== "transfer")
          .slice(0, 2 + Math.floor(random() * 3));
        if (rows.length < 2) return;
        const signed = rows.reduce(
          (sum, [, row]) => sum + (row.type === "expense" ? -row.amountMinor : row.amountMinor),
          0,
        );
        const sameType = rows.every(([, row]) => row.type === rows[0][1].type) ? rows[0][1].type : null;
        const type = sameType ?? (signed >= 0 ? "income" : "expense");
        const transactionIds = rows.map(([id]) => id);
        log.push(["merge", transactionIds, type]);
        const args = {
          transactionIds,
          categoryId: { expense: "food", income: "salary", adjustment: null }[type],
        };
        if (signed === 0) {
          assert.equal((await write(gateway, "merge_transactions", args)).payload.error, "merge_zero_amount");
          return;
        }
        const { transaction: merged } = await succeed(gateway, "merge_transactions", args);
        for (const id of transactionIds) model.delete(id);
        model.set(merged.id, {
          type,
          accountId,
          amountMinor: type === "adjustment" ? signed : Math.abs(signed),
        });
      },
    };

    for (let step = 0; step < 80; step++) {
      const kind = model.size < 4 ? "create" : pick(["create", "create", "update", "delete", "merge"]);
      await steps[kind]();
      const context = () => `seed ${seed}, step ${step}, recent operations ${JSON.stringify(log.slice(-4))}`;
      assert.deepEqual(await balances(gateway), modelBalances(), context());
    }

    const wallet = gateway.wallet();
    const createdIds = new Set(model.keys());
    assert.deepEqual(
      diffWallets(untouched, {
        ...wallet,
        transactions: wallet.transactions.filter((tx) => !createdIds.has(tx.id)),
      }),
      expectedDiff({}),
      `seed ${seed} changed records it never targeted`,
    );
  }
});

test("replaying an idempotency key adds nothing, even after the record was edited elsewhere", async () => {
  const gateway = createRecordingGateway();
  const args = { ...expense, idempotencyKey: "bank-event-1" };
  const first = await succeed(gateway, "create_transaction", args);
  await succeed(gateway, "update_transaction", { id: first.transaction.id, name: "Edited by user" });
  const before = gateway.bytes();
  const replay = await succeed(gateway, "create_transaction", args);
  assert.equal(replay.duplicate, true);
  assert.equal(replay.transaction.id, first.transaction.id);
  const bulk = await succeed(gateway, "create_transactions", { items: [args, args] });
  assert.deepEqual([bulk.createdCount, bulk.duplicateCount], [0, 2]);
  assert.equal(gateway.bytes(), before);
});

test("a sync conflict is reported, saves nothing and succeeds on retry", async () => {
  const gateway = createRecordingGateway();
  const before = gateway.bytes();
  gateway.conflicts = 2;
  assert.equal((await write(gateway, "create_transaction", expense)).payload.error, "sync_conflict");
  const rest = await handleRestApiRequest(
    { method: "POST", path: "/v1/transactions", query: {}, body: expense },
    gateway,
    authFor("write"),
  );
  assert.equal(rest.status, 409);
  assert.equal(gateway.bytes(), before);
  await succeed(gateway, "create_transaction", expense);
  assert.equal(gateway.saves, 1);
});

/** Just enough Firestore for FirestoreWalletGateway, with a hook before each commit. */
function fakeFirestore(beforeCommit) {
  const docs = new Map();
  const ref = (path) => ({
    path,
    get: async () => snapshotOf(path),
    collection: (name) => collection(`${path}/${name}`),
  });
  const snapshotOf = (path) => {
    const data = docs.get(path);
    return {
      id: path.split("/").at(-1),
      exists: data !== undefined,
      data: () => data,
      get: (field) => data?.[field],
    };
  };
  const collection = (path) => {
    const get = async () => {
      const found = [...docs.keys()]
        .filter((key) => key.startsWith(`${path}/`) && !key.slice(path.length + 1).includes("/"))
        .map(snapshotOf);
      return { docs: found, empty: found.length === 0, size: found.length };
    };
    return { doc: (id) => ref(`${path}/${id}`), orderBy: () => ({ get }), get };
  };
  let transactions = 0;
  return {
    docs,
    transactions: () => transactions,
    collection,
    async runTransaction(run) {
      transactions += 1;
      beforeCommit(transactions, docs);
      const writes = [];
      const result = await run({
        get: (target) => target.get(),
        set: (target, data) => writes.push(() => docs.set(target.path, data)),
        delete: (target) => writes.push(() => docs.delete(target.path)),
      });
      writes.forEach((apply) => apply());
      return result;
    },
  };
}

const USER = "users/synthetic-user";
const storedWallet = (docs) => decodeChunkedSnapshot([docs.get(`${USER}/wallet_backups/chunk_0`).data]);

function putWallet(docs, snapshot, cloudRevision) {
  const [chunk] = encodeChunkedSnapshot(snapshot);
  docs.set(USER, { email: "user@example.test", cloudRevision, lastWriterDeviceId: "phone" });
  docs.set(`${USER}/wallet_backups/chunk_0`, { index: 0, data: Buffer.from(chunk) });
}

test("FirestoreWalletGateway reapplies a write on top of a concurrent phone upload", async () => {
  const db = fakeFirestore((attempt, docs) => {
    if (attempt !== 1) return;
    const phone = storedWallet(docs);
    putWallet(
      docs,
      { ...phone, accounts: phone.accounts.map((a) => (a.id === "savings" ? { ...a, name: "From phone" } : a)) },
      6,
    );
  });
  putWallet(db.docs, decodeSnapshot(richWalletJson()), 5);
  const payload = await succeed(new FirestoreWalletGateway(db), "create_transaction", expense);
  assert.equal(db.transactions(), 2);
  assert.equal(payload.cloudRevision, 7);
  const wallet = storedWallet(db.docs);
  assert.equal(wallet.accounts.find((a) => a.id === "savings").name, "From phone");
  assert.equal(wallet.transactions.filter((tx) => tx.id === payload.transaction.id).length, 1);
  assert.equal(wallet.transactions.length, richWalletJson().transactions.length + 1);
});

test("FirestoreWalletGateway gives up after three conflicts without overwriting the phone", async () => {
  const db = fakeFirestore((attempt, docs) => putWallet(docs, storedWallet(docs), 100 + attempt));
  putWallet(db.docs, decodeSnapshot(richWalletJson()), 5);
  const gateway = new FirestoreWalletGateway(db);
  await assert.rejects(
    gateway.mutateWallet("synthetic-user", (snapshot) => ({
      nextSnapshot: { ...snapshot, transactions: [] },
      result: true,
    })),
    WalletSyncConflictError,
  );
  assert.equal(db.transactions(), 3);
  assert.equal(db.docs.get(USER).cloudRevision, 103);
  assert.equal(storedWallet(db.docs).transactions.length, richWalletJson().transactions.length);
});

test("FirestoreWalletGateway refuses to write once account deletion has started", async () => {
  const db = fakeFirestore((_attempt, docs) =>
    docs.set("accountDeletionJobs/synthetic-user", { status: "queued" }),
  );
  putWallet(db.docs, decodeSnapshot(richWalletJson()), 5);
  const before = Buffer.from(db.docs.get(`${USER}/wallet_backups/chunk_0`).data).toString("base64");
  const { payload } = await write(new FirestoreWalletGateway(db), "create_transaction", expense);
  assert.equal(payload.error, "account_deletion_in_progress");
  assert.equal(
    Buffer.from(db.docs.get(`${USER}/wallet_backups/chunk_0`).data).toString("base64"),
    before,
  );
});

knownIssue(
  "editing a foreign cash expense changes the cash balance",
  "wallet-snapshot.ts applyUpdateTransaction keeps the old originalAmount, and cash pockets are computed from originalAmount",
  async () => {
    const wallet = richWalletJson();
    wallet.transactions.push(
      transaction("market", {
        accountId: "cash",
        amount: { amountMinor: 1_100, currency: "USD" },
        baseAmount: { amountMinor: 1_100, currency: "USD" },
        originalAmount: { amountMinor: 1_000, currency: "EUR" },
        originalFxRate: 1.1,
      }),
    );
    const gateway = createRecordingGateway(wallet);
    const before = (await balances(gateway)).cash;
    const { isError } = await write(gateway, "update_transaction", { id: "market", amountMinor: 2_200 });
    const after = (await balances(gateway)).cash;
    assert.ok(isError || after === before - 1_100, `reported success but cash stayed at ${after}`);
  },
);

knownIssue(
  "calendar dates that do not exist are refused",
  "wallet-snapshot.ts assertIsoDate accepts 2026-02-31 and files it under 3 March",
  async () => {
    for (const occurredAt of ["2026-02-31", "2026-04-31T10:00:00Z", "2025-02-29T10:00:00"]) {
      const { isError, payload } = await write(createRecordingGateway(), "create_transaction", {
        ...expense,
        occurredAt,
      });
      assert.equal(isError, true, `${occurredAt} stored as ${payload.transaction?.occurredAt}`);
    }
  },
);

async function planAfterRecording(plan) {
  const wallet = richWalletJson();
  Object.assign(
    wallet.transactions.find((tx) => tx.id === "rent-plan"),
    { recurrenceDaysOfMonth: null, recurrenceEndDate: null, ...plan },
  );
  const gateway = createRecordingGateway(wallet);
  await succeed(gateway, "record_planned_payment_occurrence", { planId: "rent-plan" });
  return gateway.wallet().transactions.find((tx) => tx.id === "rent-plan");
}

knownIssue(
  "recording a one-time planned payment finishes it",
  "wallet-snapshot.ts advanceRecurrenceIsoDate treats 'once' as monthly; the app marks such plans finished (ledger_providers.dart)",
  async () => {
    const plan = await planAfterRecording({
      occurredAt: "2026-03-01T08:00:00.000",
      recurrenceFrequency: "once",
    });
    assert.equal(plan.status, "finished", `still ${plan.status}, next due ${plan.occurredAt}`);
  },
);

knownIssue(
  "a weekly plan on several weekdays advances to the next chosen weekday",
  "wallet-snapshot.ts ignores recurrenceDaysOfWeek; recurrence_utils.dart moves Monday to Thursday",
  async () => {
    const plan = await planAfterRecording({
      occurredAt: "2026-03-02T08:00:00.000",
      recurrenceFrequency: "weekly",
      recurrenceDaysOfWeek: [1, 4],
    });
    assert.equal(plan.occurredAt.slice(0, 10), "2026-03-05");
  },
);

knownIssue(
  "a monthly plan on several days advances to the next chosen day",
  "wallet-snapshot.ts only reads the first recurrenceDaysOfMonth; recurrence_utils.dart moves the 1st to the 15th",
  async () => {
    const plan = await planAfterRecording({
      occurredAt: "2026-03-01T08:00:00.000",
      recurrenceFrequency: "monthly",
      recurrenceDaysOfMonth: [1, 15],
    });
    assert.equal(plan.occurredAt.slice(0, 10), "2026-03-15");
  },
);
