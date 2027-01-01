import {
  WalletSyncConflictError,
  decodeChunkedSnapshot,
  decodeSnapshot,
  encodeChunkedSnapshot,
} from "../../lib/src/wallet-snapshot.js";

// Every private or unmodelled value carries this marker. No MCP or REST
// response may contain it.
export const CANARY = "CANARY";

const usd = (amountMinor) => ({ amountMinor, currency: "USD" });
const eur = (amountMinor) => ({ amountMinor, currency: "EUR" });
const jpy = (amountMinor) => ({ amountMinor, currency: "JPY" });

function account(id, overrides) {
  return {
    id,
    name: `Account ${id}`,
    type: "bank",
    currency: "USD",
    openingBalance: usd(0),
    includeInTotals: true,
    includeInReports: true,
    includeInNetWorth: true,
    showOnHome: true,
    isArchived: false,
    isDeleted: false,
    sortOrder: 0,
    encryptedDetails: {
      accountNumber: `${CANARY}-number-${id}-4111111111111111`,
      nested: { iban: `${CANARY}-iban-${id}` },
      futureSecret: `${CANARY}-secret-${id}`,
    },
    futureAccountField: { note: `${CANARY}-account-extra-${id}`, keep: [1, null, "x"] },
    ...overrides,
  };
}

export function transaction(id, overrides) {
  return {
    id,
    type: "expense",
    status: "cleared",
    source: "manual",
    accountId: "checking",
    amount: usd(1000),
    baseAmount: usd(1000),
    categoryId: "food",
    occurredAt: "2026-01-10T09:00:00.000Z",
    name: `Record ${id}`,
    tags: [],
    paymentMethod: `${CANARY}-payment-${id}`,
    attachments: [
      { id: `att-${id}`, path: `${CANARY}-path-${id}.jpg`, encryptedKey: `${CANARY}-key-${id}` },
    ],
    futureTransactionField: { deep: [{ note: `${CANARY}-tx-extra-${id}` }], keep: false },
    ...overrides,
  };
}

/** Synthetic wallet covering every record shape the MCP server can touch. */
export function richWalletJson() {
  return {
    schemaVersion: 99,
    futureRootField: { marker: `${CANARY}-root`, list: [1, { two: 2 }] },
    syncSettings: { deviceLabel: `${CANARY}-device`, unknownSetting: 7 },
    preferences: {
      baseCurrency: "USD",
      displayCurrency: "USD",
      enabledCurrencies: ["USD", "EUR", "JPY"],
      locale: "en_US",
      startDayOfMonth: 1,
      hideSkippedInHistory: false,
      futurePreference: `${CANARY}-preference`,
    },
    accounts: [
      account("checking", {
        openingBalance: usd(1_000_000),
        institution: "Example Bank",
        accountLast4: "1111",
      }),
      account("savings", { openingBalance: usd(250_000), sortOrder: 1 }),
      account("euro", { currency: "EUR", openingBalance: eur(80_000), sortOrder: 2 }),
      account("yen", { currency: "JPY", openingBalance: jpy(50_000), sortOrder: 3 }),
      account("card", {
        type: "credit_card",
        openingBalance: usd(-30_000),
        creditLimit: usd(500_000),
        cardLast4: "4242",
        sortOrder: 4,
      }),
      account("cash", {
        type: "cash",
        openingBalance: usd(20_000),
        openingBalances: [usd(20_000), eur(5_000)],
        sortOrder: 5,
      }),
      account("loan", {
        type: "loan",
        openingBalance: usd(-600_000),
        loanDetails: {
          loanKind: "borrowed",
          hideInterestInLedger: true,
          principal: usd(600_000),
          repaymentAmount: usd(25_000),
          interestRatePercent: 4.5,
          repaymentSourceAccountId: "checking",
          recurrenceFrequency: "monthly",
          futureLoanField: `${CANARY}-loan-extra`,
        },
        sortOrder: 6,
      }),
      account("lent", {
        type: "loan",
        openingBalance: usd(40_000),
        loanDetails: {
          loanKind: "lent",
          hideInterestInLedger: true,
          principal: usd(40_000),
          repaymentSourceAccountId: "checking",
        },
        sortOrder: 7,
      }),
      account("archived", { isArchived: true, sortOrder: 8 }),
      account("deleted", { isDeleted: true, sortOrder: 9 }),
    ],
    categories: [
      { id: "food", name: "Food", kind: "expense", isArchived: false, sortOrder: 0, futureCategoryField: `${CANARY}-category` },
      { id: "cafes", name: "Cafes", kind: "expense", parentId: "food", isArchived: false, sortOrder: 1 },
      { id: "salary", name: "Salary", kind: "income", isArchived: false, sortOrder: 2 },
      { id: "retired", name: "Retired", kind: "expense", isArchived: true, sortOrder: 3 },
    ],
    transactions: [
      transaction("zoneless", { occurredAt: "2026-01-05T23:45:10.123456", amount: usd(1_250), baseAmount: usd(1_250) }),
      transaction("utc", { occurredAt: "2026-01-06T12:15:00.000Z", amount: usd(2_750), baseAmount: usd(2_750) }),
      transaction("pay", { type: "income", categoryId: "salary", amount: usd(300_000), baseAmount: usd(300_000) }),
      transaction("euro-lunch", {
        accountId: "euro",
        amount: eur(1_500),
        baseAmount: usd(1_650),
        originalAmount: eur(1_500),
        originalFxRate: 1.1,
      }),
      transaction("yen-ramen", { accountId: "yen", amount: jpy(1_200), baseAmount: usd(800) }),
      transaction("move", {
        type: "transfer",
        counterAccountId: "savings",
        categoryId: null,
        amount: usd(40_000),
        baseAmount: usd(40_000),
        counterAmount: usd(40_000),
      }),
      transaction("fx-move", {
        type: "transfer",
        counterAccountId: "euro",
        categoryId: null,
        amount: usd(11_000),
        baseAmount: usd(11_000),
        counterAmount: eur(10_000),
        fxRate: 0.909090909091,
      }),
      transaction("voided", { status: "void", amount: usd(999_999), baseAmount: usd(999_999) }),
      transaction("rent-plan", {
        status: "scheduled",
        amount: usd(90_000),
        baseAmount: usd(90_000),
        occurredAt: "2026-01-31T08:00:00.000",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
        recurrenceDaysOfMonth: [31],
        recurrenceEndDate: "2027-12-31T00:00:00.000",
      }),
      transaction("loan-plan", {
        type: "loan_repayment",
        status: "scheduled",
        counterAccountId: "loan",
        categoryId: null,
        amount: usd(25_000),
        baseAmount: usd(25_000),
        counterAmount: usd(25_000),
        occurredAt: "2026-02-15T08:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
      }),
    ],
    captureCandidates: [
      { id: "cap-a", status: "pending", source: "sms", merchant: "Shop", rawText: "Paid 12.50", amountMinor: 1250, currency: "USD", pairedCandidateId: "cap-b", futureCaptureField: `${CANARY}-capture-a` },
      { id: "cap-b", status: "pending", source: "sms", merchant: "Shop", pairedCandidateId: "cap-a", futureCaptureField: `${CANARY}-capture-b` },
      { id: "cap-c", status: "pending", source: "sms", merchant: "Other", futureCaptureField: `${CANARY}-capture-c` },
      { id: "cap-done", status: "approved", source: "sms", merchant: "Done" },
    ],
    importBatches: [{ id: "batch-1", fileName: `${CANARY}-statement.csv`, futureField: [1, 2] }],
    exchangeRates: [
      { base: "EUR", quote: "USD", rate: 1.1, updatedAt: "2026-01-01T00:00:00.000Z" },
      { base: "USD", quote: "JPY", rate: 150, updatedAt: "2026-01-01T00:00:00.000Z" },
    ],
  };
}

function deepFreeze(value) {
  if (value && typeof value === "object" && !Object.isFrozen(value)) {
    Object.freeze(value);
    Object.values(value).forEach(deepFreeze);
  }
  return value;
}

/**
 * In-memory gateway that stores the wallet in the production chunk encoding, so
 * every test goes through the real codec and can compare stored bytes.
 * `conflicts` makes that many saves fail as if another device wrote first.
 */
export function createRecordingGateway(initialJson = richWalletJson()) {
  let bytes = Buffer.concat(encodeChunkedSnapshot(decodeSnapshot(initialJson)));
  let revision = 1;
  const meta = () => ({
    updatedAtToken: 1_700_000_000_000_000 + revision,
    lastWriterDeviceId: "phone",
    cloudRevision: revision,
    chunkCount: 1,
  });
  const gateway = {
    reads: 0,
    mutations: 0,
    saves: 0,
    conflicts: 0,
    bytes: () => Buffer.from(bytes).toString("base64"),
    wallet: () => JSON.parse(JSON.stringify(decodeChunkedSnapshot([bytes]))),
    async readWallet() {
      gateway.reads += 1;
      return {
        hasCloudBackup: true,
        snapshot: deepFreeze(decodeChunkedSnapshot([bytes])),
        meta: meta(),
      };
    },
    async mutateWallet(_uid, mutator) {
      gateway.mutations += 1;
      const { nextSnapshot, result } = mutator(deepFreeze(decodeChunkedSnapshot([bytes])));
      if (gateway.conflicts > 0) {
        gateway.conflicts -= 1;
        throw new WalletSyncConflictError();
      }
      bytes = Buffer.concat(encodeChunkedSnapshot(nextSnapshot));
      gateway.saves += 1;
      revision += 1;
      return { result, meta: meta() };
    },
  };
  return gateway;
}

export function authFor(scope) {
  return {
    token: {
      id: `token-${scope}`,
      uid: "synthetic-user",
      name: `${scope} token`,
      scope,
      expiresAtMs: null,
    },
  };
}

/** One valid call per tool. Keys must stay in step with MCP_TOOLS. */
export const READ_TOOL_ARGS = {
  get_wallet_summary: { days: 365 },
  list_accounts: { includeArchived: true, includeDeleted: true },
  get_account_balance: { accountId: "checking", recentLimit: 50 },
  list_transactions: { limit: 200 },
  list_planned_payments: {},
  list_loans: {},
  list_categories: { includeArchived: true },
  list_exchange_rates: {},
  check_transaction_exists: { accountId: "checking", amountMinor: 2_750 },
  match_account: { last4: "1111" },
  list_capture_candidates: { status: "all" },
};

/**
 * One valid call per write tool, with the exact wallet diff it may cause:
 * records added, records removed, and the fields changed on existing records.
 */
export const WRITE_TOOL_CASES = {
  create_transaction: {
    args: { type: "expense", accountId: "checking", amountMinor: 500, categoryId: "food" },
    diff: { added: { transactions: 1 } },
  },
  create_transactions: {
    args: {
      items: [
        { type: "income", accountId: "savings", amountMinor: 700, categoryId: "salary" },
        { type: "transfer", accountId: "checking", counterAccountId: "euro", amountMinor: 1_100 },
      ],
    },
    diff: { added: { transactions: 2 } },
  },
  dismiss_capture_candidates: {
    args: { candidateIds: ["cap-a"] },
    diff: { changed: { "captureCandidates/cap-a": ["status"], "captureCandidates/cap-b": ["status"] } },
  },
  record_planned_payment_occurrence: {
    args: { planId: "rent-plan" },
    diff: { added: { transactions: 1 }, changed: { "transactions/rent-plan": ["occurredAt"] } },
  },
  update_transaction: {
    args: { id: "utc", amountMinor: 3_000, name: "Renamed", tags: ["work"] },
    diff: { changed: { "transactions/utc": ["amount", "baseAmount", "name", "tags"] } },
  },
  delete_transaction: {
    args: { id: "euro-lunch" },
    diff: { removed: ["transactions/euro-lunch"] },
  },
  merge_transactions: {
    args: { transactionIds: ["zoneless", "utc"] },
    diff: { added: { transactions: 1 }, removed: ["transactions/utc", "transactions/zoneless"] },
  },
  create_planned_payment: {
    args: {
      type: "expense",
      accountId: "checking",
      amountMinor: 900,
      categoryId: "food",
      recurrenceFrequency: "weekly",
      occurredAt: "2026-03-01T08:00:00Z",
    },
    diff: { added: { transactions: 1 } },
  },
  record_loan_repayment: {
    args: { loanAccountId: "loan", amountMinor: 25_000 },
    diff: { added: { transactions: 1 } },
  },
  create_account: {
    args: { name: "New wallet", type: "bank", currency: "EUR", openingBalanceMinor: 100 },
    diff: { added: { accounts: 1 } },
  },
  update_account: {
    args: { id: "checking", name: "Renamed", isArchived: true },
    diff: {
      changed: {
        "accounts/checking": ["isArchived", "name"],
        "transactions/loan-plan": ["status"],
        "transactions/rent-plan": ["status"],
      },
    },
  },
};

const REST_READS = [
  ["/v1/health", {}],
  ["/v1/summary", { days: "365" }, "get_wallet_summary"],
  ["/v1/accounts", { includeArchived: "true", includeDeleted: "true" }, "list_accounts"],
  ["/v1/accounts/match", { last4: "1111" }, "match_account"],
  ["/v1/accounts/checking", { recentLimit: "50" }, "get_account_balance"],
  ["/v1/transactions", { limit: "200" }, "list_transactions"],
  ["/v1/transactions/exists", { accountId: "checking", amountMinor: "2750" }, "check_transaction_exists"],
  ["/v1/capture-candidates", { status: "all" }, "list_capture_candidates"],
  ["/v1/plans", {}, "list_planned_payments"],
  ["/v1/loans", {}, "list_loans"],
  ["/v1/categories", { includeArchived: "true" }, "list_categories"],
].map(([path, query, tool]) => ({ method: "GET", path, query, body: undefined, tool }));

function restWrite(method, path, tool, pathArg) {
  const body = { ...WRITE_TOOL_CASES[tool].args };
  delete body[pathArg];
  return { method, path, query: {}, body, tool };
}

const REST_WRITES = [
  restWrite("POST", "/v1/accounts", "create_account"),
  restWrite("PATCH", "/v1/accounts/checking", "update_account", "id"),
  restWrite("POST", "/v1/transactions", "create_transaction"),
  restWrite("POST", "/v1/transactions/bulk", "create_transactions"),
  restWrite("POST", "/v1/transactions/merge", "merge_transactions"),
  restWrite("PATCH", "/v1/transactions/utc", "update_transaction", "id"),
  restWrite("DELETE", "/v1/transactions/euro-lunch", "delete_transaction", "id"),
  restWrite("POST", "/v1/capture-candidates/dismiss", "dismiss_capture_candidates"),
  restWrite("POST", "/v1/plans", "create_planned_payment"),
  restWrite("POST", "/v1/plans/rent-plan/record", "record_planned_payment_occurrence", "planId"),
  restWrite("POST", "/v1/loans/loan/repayments", "record_loan_repayment", "loanAccountId"),
];

export const REST_ROUTES = { reads: REST_READS, writes: REST_WRITES };

const COLLECTIONS = [
  "accounts",
  "categories",
  "transactions",
  "captureCandidates",
  "importBatches",
];

/** Exact difference between two wallets, keyed `collection/id`. */
export function diffWallets(before, after) {
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const diff = { root: [], added: {}, removed: [], changed: {}, reordered: [] };
  for (const key of new Set([...Object.keys(before), ...Object.keys(after)])) {
    if (!COLLECTIONS.includes(key) && !same(before[key], after[key])) diff.root.push(key);
  }
  for (const name of COLLECTIONS) {
    const old = new Map(before[name].map((row) => [row.id, row]));
    const next = new Map(after[name].map((row) => [row.id, row]));
    const added = [...next.keys()].filter((id) => !old.has(id));
    if (added.length > 0) diff.added[name] = added.length;
    const kept = [...old.keys()].filter((id) => next.has(id));
    if (!same(kept, [...next.keys()].filter((id) => old.has(id)))) diff.reordered.push(name);
    for (const [id, row] of old) {
      const updated = next.get(id);
      if (!updated) {
        diff.removed.push(`${name}/${id}`);
        continue;
      }
      const fields = [...new Set([...Object.keys(row), ...Object.keys(updated)])]
        .filter((field) => !same(row[field], updated[field]))
        .sort();
      if (fields.length > 0) diff.changed[`${name}/${id}`] = fields;
    }
  }
  diff.removed.sort();
  return diff;
}

export const expectedDiff = (diff) => ({
  root: [],
  added: {},
  removed: [],
  changed: {},
  reordered: [],
  ...diff,
});
