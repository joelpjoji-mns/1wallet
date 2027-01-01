import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  MAX_ACTIVE_TOKENS_PER_USER,
  McpHttpError,
  assertTokenAccess,
  computeTokenStatus,
  extractBearerToken,
  generateMcpToken,
  parseMcpToken,
  validateTokenCreation,
  verifyTokenHash,
} from "../lib/src/mcp-tokens.js";
import {
  WalletSyncConflictError,
  WalletValidationError,
  accountBalanceMap,
  applyCreatePlannedPayment,
  applyMergeTransactions,
  applyRecordLoanRepayment,
  decodeChunkedSnapshot,
  decodeSnapshot,
  encodeChunkedSnapshot,
  encodeSnapshot,
  existingLoanEmi,
  formatMoney,
  hasWriteConflict,
  isPastLoan,
  loanOutstandingMinor,
  loanRepaidMinor,
  nextCloudRevision,
} from "../lib/src/wallet-snapshot.js";
import {
  handleJsonRpcMessage,
  handleRestApiRequest,
} from "../lib/src/mcp-server.js";
import "./ledger-math-contract.suite.mjs";
import "./mcp-authorization.suite.mjs";
import "./mcp-audit-fixes.suite.mjs";
import "./mcp-pagination.suite.mjs";
import "./mcp-privacy.suite.mjs";
import "./mcp-write-isolation.suite.mjs";

function sampleSnapshot() {
  return decodeSnapshot({
    preferences: {
      baseCurrency: "USD",
      displayCurrency: "USD",
      enabledCurrencies: ["USD"],
      locale: "en_US",
      startDayOfMonth: 1,
      hideSkippedInHistory: false,
      futureUnknownPref: "keep-me",
    },
    accounts: [
      {
        id: "acc-bank",
        name: "Primary Checking",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 500000, currency: "USD" },
        encryptedDetails: { accountNumber: "cipher-blob-xyz" },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 0,
      },
      {
        id: "acc-loan",
        name: "Auto Loan",
        type: "loan",
        currency: "USD",
        openingBalance: { amountMinor: -1200000, currency: "USD" },
        loanDetails: {
          loanKind: "borrowed",
          principal: { amountMinor: 1200000, currency: "USD" },
          repaymentAmount: { amountMinor: 35000, currency: "USD" },
          interestRatePercent: 5.5,
          repaymentSourceAccountId: "acc-bank",
          recurrenceFrequency: "monthly",
          recurrenceInterval: 1,
        },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 1,
      },
      {
        id: "acc-deleted",
        name: "Old Closed Bank",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 99900, currency: "USD" },
        isDeleted: true,
        sortOrder: 2,
      },
    ],
    categories: [
      { id: "cat-food", name: "Dining", kind: "expense", isArchived: false, sortOrder: 0 },
      { id: "cat-sal", name: "Salary", kind: "income", isArchived: false, sortOrder: 1 },
    ],
    transactions: [
      {
        id: "tx-1",
        type: "expense",
        status: "cleared",
        source: "manual",
        accountId: "acc-bank",
        amount: { amountMinor: 2550, currency: "USD" },
        baseAmount: { amountMinor: 2550, currency: "USD" },
        categoryId: "cat-food",
        occurredAt: new Date(Date.now() - 86_400_000).toISOString(),
        name: "Blue Bottle Coffee",
        tags: ["coffee"],
      },
      {
        id: "tx-emi",
        type: "loan_repayment",
        status: "scheduled",
        source: "manual",
        accountId: "acc-bank",
        counterAccountId: "acc-loan",
        amount: { amountMinor: 35000, currency: "USD" },
        baseAmount: { amountMinor: 35000, currency: "USD" },
        counterAmount: { amountMinor: 35000, currency: "USD" },
        occurredAt: new Date(Date.now() + 7 * 86_400_000).toISOString(),
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
        name: "Auto Loan EMI",
      },
      {
        id: "tx-deleted-plan",
        type: "expense",
        status: "scheduled",
        source: "manual",
        accountId: "acc-deleted",
        amount: { amountMinor: 1000, currency: "USD" },
        baseAmount: { amountMinor: 1000, currency: "USD" },
        occurredAt: new Date(Date.now() + 86_400_000).toISOString(),
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
        name: "Should Be Hidden",
      },
    ],
  });
}

function createMemoryGateway(initial) {
  let snapshot = initial;
  let revision = initial ? 4 : 0;
  let updatedAtToken = initial ? 1_700_000_000_000_000 : null;
  return {
    getCurrentSnapshot: () => snapshot,
    async readWallet() {
      if (!snapshot) {
        return {
          hasCloudBackup: false,
          snapshot: null,
          meta: {
            updatedAtToken: null,
            lastWriterDeviceId: null,
            cloudRevision: null,
            chunkCount: 0,
          },
        };
      }
      return {
        hasCloudBackup: true,
        snapshot,
        meta: {
          updatedAtToken,
          lastWriterDeviceId: "flutter-phone",
          cloudRevision: revision,
          chunkCount: 1,
        },
      };
    },
    async mutateWallet(_uid, mutator) {
      if (!snapshot) throw new Error("no backup");
      const { nextSnapshot, result } = mutator(snapshot);
      snapshot = nextSnapshot;
      revision += 1;
      updatedAtToken = (updatedAtToken ?? 0) + 1_000_000;
      return {
        result,
        meta: {
          updatedAtToken,
          lastWriterDeviceId: "1wallet-mcp-server",
          cloudRevision: revision,
          chunkCount: 1,
        },
      };
    },
  };
}

test("MCP account rename preserves existing transaction dates, balances and private fields", async () => {
  const { snapshot: input, balances } = JSON.parse(readFileSync(
    new URL("../../test/fixtures/wallet_codec_contract.json", import.meta.url),
    "utf8",
  ));
  const original = decodeSnapshot(input);
  const gateway = createMemoryGateway(original);
  const auth = {
    token: { id: "fixture-token", uid: input.userId, scope: "write", expiresAtMs: null },
  };
  const response = await handleRestApiRequest(
    { method: "PATCH", path: "/v1/accounts/yen", body: { name: "Renamed yen" } },
    gateway,
    auth,
  );
  assert.equal(response.status, 200, JSON.stringify(response.body));

  const stored = decodeChunkedSnapshot(encodeChunkedSnapshot(gateway.getCurrentSnapshot()));
  const encoded = encodeSnapshot(stored);
  const yen = stored.accounts.find((account) => account.id === "yen");
  assert.equal(yen.name, "Renamed yen");
  assert.deepEqual(yen.encryptedDetails, input.accounts[0].encryptedDetails);
  assert.deepEqual(encoded.futureRootData, input.futureRootData);
  assert.deepEqual(encoded.transactions, encodeSnapshot(original).transactions);
  for (const expected of input.transactions) {
    const actual = encoded.transactions.find((tx) => tx.id === expected.id);
    assert.equal(actual.occurredAt, expected.occurredAt, expected.id);
    assert.deepEqual(actual.futureClientData, expected.futureClientData, expected.id);
  }
  assert.deepEqual(Object.fromEntries(accountBalanceMap(stored)), balances);

  const read = await handleRestApiRequest(
    { method: "GET", path: "/v1/accounts/yen", query: {} },
    gateway,
    { token: { ...auth.token, scope: "read" } },
  );
  assert.equal(read.status, 200, JSON.stringify(read.body));
  for (const result of [response, read]) {
    const payload = JSON.stringify(result.body);
    assert.match(payload, /Renamed yen/);
    assert.doesNotMatch(payload, /encryptedDetails|synthetic-ciphertext-not-for-clients/);
  }
});

test("token generation, parsing, constant-time hash verification, and status lifecycle", () => {
  const gen = generateMcpToken();
  assert.equal(gen.rawToken.startsWith("1w_mcp_"), true);
  assert.equal(gen.tokenPrefix.startsWith("1w_mcp_"), true);

  const bearer = extractBearerToken(`Bearer ${gen.rawToken}`);
  assert.equal(bearer, gen.rawToken);
  assert.equal(extractBearerToken("Basic abc"), null);

  const parsed = parseMcpToken(bearer);
  assert.ok(parsed);
  assert.equal(parsed.tokenId, gen.tokenId);
  assert.equal(verifyTokenHash(parsed.tokenHash, gen.tokenHash), true);
  assert.equal(verifyTokenHash("a".repeat(64), gen.tokenHash), false);
  assert.equal(parseMcpToken("1w_mcp_badformat"), null);

  const now = 1_700_000_000_000;
  assert.equal(computeTokenStatus({ expiresAtMs: null, revokedAtMs: null }, now), "active");
  assert.equal(computeTokenStatus({ expiresAtMs: now + 1000, revokedAtMs: null }, now), "active");
  assert.equal(computeTokenStatus({ expiresAtMs: now, revokedAtMs: null }, now), "expired");
  assert.equal(computeTokenStatus({ expiresAtMs: now + 1000, revokedAtMs: now - 5 }, now), "revoked");
});

test("token creation validates scopes, names, custom expiry, and active limit", () => {
  const now = 1_700_000_000_000;
  const ok = validateTokenCreation(
    { name: "  Claude   Desktop ", scope: "read", expiresInDays: 30 },
    now,
    [],
  );
  assert.equal(ok.name, "Claude Desktop");
  assert.equal(ok.scope, "read");
  assert.equal(ok.expiresAtMs, now + 30 * 86_400_000);

  const never = validateTokenCreation({ name: "Long-lived", scope: "write", expiresInDays: null }, now, []);
  assert.equal(never.expiresAtMs, null);

  assert.throws(
    () => validateTokenCreation({ name: "x", scope: "admin" }, now, []),
    (err) => err instanceof McpHttpError && err.code === "invalid_scope",
  );
  assert.throws(
    () =>
      validateTokenCreation(
        { name: "x", scope: "read", expiresAt: new Date(now - 5_000).toISOString() },
        now,
        [],
      ),
    (err) => err instanceof McpHttpError && err.code === "expiry_in_past",
  );
  assert.throws(
    () =>
      validateTokenCreation({ name: "x", scope: "read", expiresInDays: 500 }, now, []),
    (err) => err instanceof McpHttpError && err.code === "invalid_expiry",
  );

  const fullActive = Array.from({ length: MAX_ACTIVE_TOKENS_PER_USER }, (_, i) => ({
    id: `t_${i}`,
    uid: "u1",
    name: `T${i}`,
    tokenHash: "a".repeat(64),
    tokenPrefix: "1w_mcp_...",
    scope: "read",
    createdAtMs: now,
    expiresAtMs: now + 100_000,
    revokedAtMs: null,
    lastUsedAtMs: null,
    usageCount: 0,
  }));
  assert.throws(
    () => validateTokenCreation({ name: "OneTooMany", scope: "read" }, now, fullActive),
    (err) => err instanceof McpHttpError && err.code === "token_limit_reached",
  );
});

test("assertTokenAccess enforces expiry, revocation, deletion tombstone, and scope", () => {
  const gen = generateMcpToken();
  const now = 1_700_000_000_000;
  const record = {
    id: gen.tokenId,
    uid: "user-1",
    name: "Claude",
    tokenHash: gen.tokenHash,
    tokenPrefix: gen.tokenPrefix,
    scope: "read",
    createdAtMs: now - 10_000,
    expiresAtMs: now + 5_000,
    revokedAtMs: null,
    lastUsedAtMs: null,
    usageCount: 0,
  };

  // Active right before expiry
  assertTokenAccess(record, gen.tokenHash, {
    deletionInProgress: false,
    requiredScope: "read",
    nowMs: now + 4_999,
  });

  // Read-only fails when write scope required
  assert.throws(
    () =>
      assertTokenAccess(record, gen.tokenHash, {
        deletionInProgress: false,
        requiredScope: "write",
        nowMs: now,
      }),
    (err) => err instanceof McpHttpError && err.statusCode === 403 && err.code === "insufficient_scope",
  );

  // Fails exactly at expiry timestamp
  assert.throws(
    () =>
      assertTokenAccess(record, gen.tokenHash, {
        deletionInProgress: false,
        requiredScope: "read",
        nowMs: now + 5_000,
      }),
    (err) => err instanceof McpHttpError && err.statusCode === 401 && err.code === "token_expired",
  );

  // Fails when revoked
  assert.throws(
    () =>
      assertTokenAccess(
        { ...record, revokedAtMs: now - 100 },
        gen.tokenHash,
        { deletionInProgress: false, requiredScope: "read", nowMs: now },
      ),
    (err) => err instanceof McpHttpError && err.statusCode === 401 && err.code === "token_revoked",
  );

  // Fails during account deletion tombstone
  assert.throws(
    () =>
      assertTokenAccess(record, gen.tokenHash, {
        deletionInProgress: true,
        requiredScope: "read",
        nowMs: now,
      }),
    (err) => err instanceof McpHttpError && err.statusCode === 403 && err.code === "account_deletion_in_progress",
  );
});

test("gzip chunk roundtrip preserves unknown keys and encryptedDetails untouched", () => {
  const original = sampleSnapshot();
  const chunks = encodeChunkedSnapshot(original);
  assert.equal(chunks.length, 1);
  const restored = decodeChunkedSnapshot(chunks);
  assert.equal(restored.preferences.futureUnknownPref, "keep-me");
  assert.deepEqual(restored.accounts[0].encryptedDetails, {
    accountNumber: "cipher-blob-xyz",
  });

  const balances = accountBalanceMap(restored);
  assert.equal(balances.get("acc-bank")?.amountMinor, 497450); // 500000 - 2550
  assert.equal(formatMoney({ amountMinor: 497450, currency: "USD" }), "$4,974.50");
});

test("cloudRevision conflict detection and nextCloudRevision guards", () => {
  assert.equal(nextCloudRevision(null), 1);
  assert.equal(nextCloudRevision(4), 5);
  assert.equal(
    hasWriteConflict(
      { cloudRevision: 5, updatedAtToken: 1000 },
      { cloudRevision: 4, updatedAtToken: 1000 },
    ),
    true,
  );
  assert.equal(
    hasWriteConflict(
      { cloudRevision: 5, updatedAtToken: 2000 },
      { cloudRevision: 5, updatedAtToken: 1000 },
    ),
    true,
  );
  assert.equal(
    hasWriteConflict(
      { cloudRevision: 5, updatedAtToken: 1000 },
      { cloudRevision: 5, updatedAtToken: 1000 },
    ),
    false,
  );
});

test("MCP JSON-RPC read tools, resource reads, and read-only guard on write tools", async () => {
  const gateway = createMemoryGateway(sampleSnapshot());
  const readToken = {
    id: "tok-read",
    uid: "u1",
    name: "Reader",
    tokenHash: "a".repeat(64),
    tokenPrefix: "1w_mcp_tok...",
    scope: "read",
    createdAtMs: 0,
    expiresAtMs: null,
    revokedAtMs: null,
    lastUsedAtMs: null,
    usageCount: 0,
  };

  // initialize
  const initRes = await handleJsonRpcMessage(
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-03-26" } },
    gateway,
    { token: readToken },
  );
  assert.equal(initRes.result.protocolVersion, "2025-03-26");
  assert.equal(initRes.result.serverInfo.name, "1wallet-mcp");
  // SEC-8: serverInfo.version comes from this package, never a stale literal.
  const fnPkg = JSON.parse((await import("node:fs")).readFileSync(new URL("../package.json", import.meta.url), "utf8"));
  assert.equal(initRes.result.serverInfo.version, fnPkg.version);

  // notifications/initialized returns null (202 Accepted)
  const notifRes = await handleJsonRpcMessage(
    { jsonrpc: "2.0", method: "notifications/initialized" },
    gateway,
    { token: readToken },
  );
  assert.equal(notifRes, null);

  // list_accounts redacts encryptedDetails and excludes deleted by default
  const accRes = await handleJsonRpcMessage(
    { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "list_accounts", arguments: {} } },
    gateway,
    { token: readToken },
  );
  const accountsPayload = accRes.result.structuredContent;
  assert.equal(accountsPayload.count, 2);
  assert.equal(accountsPayload.accounts[0].hasEncryptedDetails, true);
  assert.equal(accountsPayload.accounts[0].encryptedDetails, undefined);
  assert.equal(accountsPayload.accounts[0].balanceMinor, 497450);

  // list_planned_payments omits deleted account's plan
  const planRes = await handleJsonRpcMessage(
    { jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "list_planned_payments", arguments: {} } },
    gateway,
    { token: readToken },
  );
  assert.equal(planRes.result.structuredContent.count, 1);
  assert.equal(planRes.result.structuredContent.plannedPayments[0].id, "tx-emi");

  // write tool blocked by read-only token
  const writeAttempt = await handleJsonRpcMessage(
    {
      jsonrpc: "2.0",
      id: 4,
      method: "tools/call",
      params: {
        name: "create_transaction",
        arguments: { type: "expense", accountId: "acc-bank", amountMinor: 1200, name: "Snack" },
      },
    },
    gateway,
    { token: readToken },
  );
  assert.equal(writeAttempt.result.isError, true);
  assert.equal(writeAttempt.result.structuredContent.error, "insufficient_scope");

  // resources/read works
  const resRead = await handleJsonRpcMessage(
    { jsonrpc: "2.0", id: 5, method: "resources/read", params: { uri: "1wallet://loans" } },
    gateway,
    { token: readToken },
  );
  const loansData = JSON.parse(resRead.result.contents[0].text);
  assert.equal(loansData.loans.length, 1);
  assert.equal(loansData.loans[0].remainingMinor, 1200000);
});

test("Write-scoped MCP tools & REST API mutate wallet safely and reject floats", async () => {
  const gateway = createMemoryGateway(sampleSnapshot());
  const writeToken = {
    id: "tok-write",
    uid: "u1",
    name: "Writer",
    tokenHash: "b".repeat(64),
    tokenPrefix: "1w_mcp_wri...",
    scope: "write",
    createdAtMs: 0,
    expiresAtMs: null,
    revokedAtMs: null,
    lastUsedAtMs: null,
    usageCount: 0,
  };

  // Reject float amountMinor
  const floatErr = await handleRestApiRequest(
    {
      method: "POST",
      path: "/v1/transactions",
      query: {},
      body: { type: "expense", accountId: "acc-bank", amountMinor: 12.5 },
    },
    gateway,
    { token: writeToken },
  );
  assert.equal(floatErr.status, 400);
  assert.equal(floatErr.body.error, "invalid_amount");

  // Create transaction succeeds and updates balance + cloudRevision
  const createdRes = await handleRestApiRequest(
    {
      method: "POST",
      path: "/v1/transactions",
      query: {},
      body: {
        type: "expense",
        accountId: "acc-bank",
        categoryId: "cat-food",
        amountMinor: 1500,
        name: "Lunch",
      },
    },
    gateway,
    { token: writeToken },
  );
  assert.equal(createdRes.status, 201);
  assert.equal(createdRes.body.cloudRevision, 5);
  assert.equal(createdRes.body.transaction.amountMinor, 1500);

  // Record loan repayment using saved repaymentSourceAccountId
  const repayRes = await handleJsonRpcMessage(
    {
      jsonrpc: "2.0",
      id: 9,
      method: "tools/call",
      params: {
        name: "record_loan_repayment",
        arguments: { loanAccountId: "acc-loan", amountMinor: 35000 },
      },
    },
    gateway,
    { token: writeToken },
  );
  assert.equal(repayRes.result.isError, undefined);
  assert.equal(repayRes.result.structuredContent.cloudRevision, 6);

  // Verify updated balances and preserved encryptedDetails
  const bal = accountBalanceMap(gateway.getCurrentSnapshot());
  assert.equal(bal.get("acc-bank")?.amountMinor, 500000 - 2550 - 1500 - 35000);
  assert.equal(bal.get("acc-loan")?.amountMinor, -1200000 + 35000);
  assert.deepEqual(gateway.getCurrentSnapshot().accounts[0].encryptedDetails, {
    accountNumber: "cipher-blob-xyz",
  });
});

test("Empty/unsynced cloud wallet returns clean notice without fabricating empty backup", async () => {
  const gateway = createMemoryGateway(null);
  const writeToken = {
    id: "tok-write",
    uid: "u-new",
    name: "Writer",
    tokenHash: "b".repeat(64),
    tokenPrefix: "1w_mcp_wri...",
    scope: "write",
    createdAtMs: 0,
    expiresAtMs: null,
    revokedAtMs: null,
    lastUsedAtMs: null,
    usageCount: 0,
  };

  const summary = await handleRestApiRequest(
    { method: "GET", path: "/v1/summary", query: {}, body: undefined },
    gateway,
    { token: writeToken },
  );
  assert.equal(summary.status, 200);
  assert.equal(summary.body.hasCloudBackup, false);
});

test("Strict MCP validation covers income/expense/transfer, category kind, archived records, FX, delete, and merge", async () => {
  const base = decodeSnapshot({
    preferences: {
      baseCurrency: "USD",
      displayCurrency: "USD",
      enabledCurrencies: ["USD", "EUR"],
      locale: "en_US",
      startDayOfMonth: 1,
      hideSkippedInHistory: false,
    },
    accounts: [
      {
        id: "acc-bank",
        name: "Checking",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 100000, currency: "USD" },
        isArchived: false,
        isDeleted: false,
        sortOrder: 0,
      },
      {
        id: "acc-savings",
        name: "Savings",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 50000, currency: "USD" },
        isArchived: false,
        isDeleted: false,
        sortOrder: 1,
      },
      {
        id: "acc-eur",
        name: "Euro Account",
        type: "bank",
        currency: "EUR",
        openingBalance: { amountMinor: 20000, currency: "EUR" },
        isArchived: false,
        isDeleted: false,
        sortOrder: 2,
      },
      {
        id: "acc-card",
        name: "Credit Card",
        type: "credit_card",
        currency: "USD",
        openingBalance: { amountMinor: 0, currency: "USD" },
        isArchived: false,
        isDeleted: false,
        sortOrder: 3,
      },
      {
        id: "acc-archived",
        name: "Archived Bank",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 10000, currency: "USD" },
        isArchived: true,
        isDeleted: false,
        sortOrder: 4,
      },
    ],
    categories: [
      { id: "cat-food", name: "Dining", kind: "expense", isArchived: false, sortOrder: 0 },
      { id: "cat-sal", name: "Salary", kind: "income", isArchived: false, sortOrder: 1 },
      { id: "cat-old", name: "Old Expense", kind: "expense", isArchived: true, sortOrder: 2 },
    ],
    transactions: [
      {
        id: "tx-exp-1",
        type: "expense",
        status: "cleared",
        source: "manual",
        accountId: "acc-bank",
        amount: { amountMinor: 1200, currency: "USD" },
        baseAmount: { amountMinor: 1200, currency: "USD" },
        categoryId: "cat-food",
        occurredAt: "2026-12-20T10:00:00.000Z",
        name: "Coffee A",
        tags: ["Morning"],
      },
      {
        id: "tx-exp-2",
        type: "expense",
        status: "cleared",
        source: "manual",
        accountId: "acc-bank",
        amount: { amountMinor: 800, currency: "USD" },
        baseAmount: { amountMinor: 800, currency: "USD" },
        categoryId: "cat-food",
        occurredAt: "2026-12-21T10:00:00.000Z",
        name: "Coffee B",
        tags: ["morning", "cafe"],
      },
      {
        id: "tx-inc-1",
        type: "income",
        status: "cleared",
        source: "manual",
        accountId: "acc-bank",
        amount: { amountMinor: 1200, currency: "USD" },
        baseAmount: { amountMinor: 1200, currency: "USD" },
        categoryId: "cat-sal",
        occurredAt: "2026-12-22T10:00:00.000Z",
        name: "Reimbursement",
      },
      {
        id: "tx-other-acc",
        type: "expense",
        status: "cleared",
        source: "manual",
        accountId: "acc-savings",
        amount: { amountMinor: 500, currency: "USD" },
        baseAmount: { amountMinor: 500, currency: "USD" },
        categoryId: "cat-food",
        occurredAt: "2026-12-22T11:00:00.000Z",
        name: "Other",
      },
      {
        id: "tx-xfer",
        type: "transfer",
        status: "cleared",
        source: "manual",
        accountId: "acc-bank",
        counterAccountId: "acc-savings",
        amount: { amountMinor: 2500, currency: "USD" },
        baseAmount: { amountMinor: 2500, currency: "USD" },
        counterAmount: { amountMinor: 2500, currency: "USD" },
        occurredAt: "2026-12-22T12:00:00.000Z",
        name: "To Savings",
      },
      {
        id: "tx-plan",
        type: "expense",
        status: "scheduled",
        source: "manual",
        accountId: "acc-bank",
        amount: { amountMinor: 1000, currency: "USD" },
        baseAmount: { amountMinor: 1000, currency: "USD" },
        occurredAt: "2026-12-30T10:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
        name: "Monthly Plan",
      },
    ],
  });

  const gateway = createMemoryGateway(base);
  const auth = {
    token: {
      id: "tok-write",
      uid: "u1",
      name: "Writer",
      tokenHash: "b".repeat(64),
      tokenPrefix: "1w_mcp_wri...",
      scope: "write",
      createdAtMs: 0,
      expiresAtMs: null,
      revokedAtMs: null,
      lastUsedAtMs: null,
      usageCount: 0,
    },
  };

  const call = (name, args) =>
    handleJsonRpcMessage(
      { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } },
      gateway,
      auth,
    ).then((r) => r.result);

  // 1. Missing categoryId rejected on expense & income
  const missingExpCat = await call("create_transaction", {
    type: "expense",
    accountId: "acc-bank",
    amountMinor: 500,
  });
  assert.equal(missingExpCat.isError, true);
  assert.equal(missingExpCat.structuredContent.error, "category_required");

  const missingIncCat = await call("create_transaction", {
    type: "income",
    accountId: "acc-bank",
    amountMinor: 500,
    categoryId: "   ",
  });
  assert.equal(missingIncCat.isError, true);
  assert.equal(missingIncCat.structuredContent.error, "category_required");

  // 2. Category kind mismatch: income category on expense
  const catMismatch1 = await call("create_transaction", {
    type: "expense",
    accountId: "acc-bank",
    amountMinor: 500,
    categoryId: "cat-sal",
  });
  assert.equal(catMismatch1.isError, true);
  assert.equal(catMismatch1.structuredContent.error, "category_kind_mismatch");

  // 2. Category kind mismatch: expense category on income
  const catMismatch2 = await call("create_transaction", {
    type: "income",
    accountId: "acc-bank",
    amountMinor: 500,
    categoryId: "cat-food",
  });
  assert.equal(catMismatch2.isError, true);
  assert.equal(catMismatch2.structuredContent.error, "category_kind_mismatch");

  // 3. Archived category rejected
  const archivedCat = await call("create_transaction", {
    type: "expense",
    accountId: "acc-bank",
    amountMinor: 500,
    categoryId: "cat-old",
  });
  assert.equal(archivedCat.isError, true);
  assert.equal(archivedCat.structuredContent.error, "category_archived");

  // 4. Category rejected on transfer
  const xferCat = await call("create_transaction", {
    type: "transfer",
    accountId: "acc-bank",
    counterAccountId: "acc-savings",
    amountMinor: 1000,
    categoryId: "cat-food",
  });
  assert.equal(xferCat.isError, true);
  assert.equal(xferCat.structuredContent.error, "category_not_allowed_for_transfer");

  // 5. Archived account rejected
  const archivedAcc = await call("create_transaction", {
    type: "expense",
    accountId: "acc-archived",
    amountMinor: 500,
  });
  assert.equal(archivedAcc.isError, true);
  assert.equal(archivedAcc.structuredContent.error, "account_archived");

  // 6. Currency mismatch on non-cash account
  const currencyMismatch = await call("create_transaction", {
    type: "expense",
    accountId: "acc-bank",
    amountMinor: 500,
    currency: "EUR",
  });
  assert.equal(currencyMismatch.isError, true);
  assert.equal(currencyMismatch.structuredContent.error, "currency_mismatch");

  // 7. Cross-currency transfer without FX rate or explicit counterAmountMinor fails cleanly
  const missingFx = await call("create_transaction", {
    type: "transfer",
    accountId: "acc-bank",
    counterAccountId: "acc-eur",
    amountMinor: 1000,
  });
  assert.equal(missingFx.isError, true);
  assert.equal(missingFx.structuredContent.error, "missing_fx_rate");

  // 8. Cross-currency transfer WITH explicit counterAmountMinor succeeds
  const okFxTransfer = await call("create_transaction", {
    type: "transfer",
    accountId: "acc-bank",
    counterAccountId: "acc-eur",
    amountMinor: 1000,
    counterAmountMinor: 920,
    name: "Wire to EUR",
  });
  assert.equal(okFxTransfer.isError, undefined);
  assert.equal(okFxTransfer.structuredContent.transaction.counterAmountMinor, 920);
  assert.equal(okFxTransfer.structuredContent.transaction.counterCurrency, "EUR");
  assert.equal(okFxTransfer.structuredContent.transaction.counterFormattedAmount, "€9.20");
  assert.equal(okFxTransfer.structuredContent.transaction.fxRate, 0.92);

  // 8b. Cross-currency transfer with stored FX rate auto-computes counterAmountMinor when omitted
  const fxSnap = gateway.getCurrentSnapshot();
  fxSnap.exchangeRates.push({
    base: "GBP",
    quote: "INR",
    rate: 120.5,
    asOfDate: "2026-12-20T00:00:00.000Z",
    provider: "test",
  });
  fxSnap.accounts.push(
    {
      id: "acc-gbp",
      name: "UK Bank",
      type: "bank",
      currency: "GBP",
      openingBalance: { amountMinor: 10000, currency: "GBP" },
      includeInTotals: true,
      includeInReports: true,
      includeInNetWorth: true,
      showOnHome: true,
      isArchived: false,
      isDeleted: false,
      sortOrder: 5,
    },
    {
      id: "acc-inr",
      name: "India Bank",
      type: "bank",
      currency: "INR",
      openingBalance: { amountMinor: 0, currency: "INR" },
      includeInTotals: true,
      includeInReports: true,
      includeInNetWorth: true,
      showOnHome: true,
      isArchived: false,
      isDeleted: false,
      sortOrder: 6,
    },
  );
  const autoFxTransfer = await call("create_transaction", {
    type: "transfer",
    accountId: "acc-gbp",
    counterAccountId: "acc-inr",
    amountMinor: 1000,
    name: "Send 10 GBP to India",
  });
  assert.equal(autoFxTransfer.isError, undefined);
  assert.equal(autoFxTransfer.structuredContent.transaction.counterAmountMinor, 120500);
  assert.equal(autoFxTransfer.structuredContent.transaction.counterCurrency, "INR");
  assert.equal(autoFxTransfer.structuredContent.transaction.fxRate, 120.5);

  // 9. card_payment requires credit_card destination
  const badCardPay = await call("create_transaction", {
    type: "card_payment",
    accountId: "acc-bank",
    counterAccountId: "acc-savings",
    amountMinor: 500,
  });
  assert.equal(badCardPay.isError, true);
  assert.equal(badCardPay.structuredContent.error, "invalid_counter_account_type");

  // 10. Valid card_payment to credit_card succeeds
  const okCardPay = await call("create_transaction", {
    type: "card_payment",
    accountId: "acc-bank",
    counterAccountId: "acc-card",
    amountMinor: 500,
  });
  assert.equal(okCardPay.isError, undefined);

  // 11. update_transaction validates category kind mismatch and prevents clearing category
  const badUpdateCat = await call("update_transaction", {
    id: "tx-exp-1",
    categoryId: "cat-sal",
  });
  assert.equal(badUpdateCat.isError, true);
  assert.equal(badUpdateCat.structuredContent.error, "category_kind_mismatch");

  const clearUpdateCat = await call("update_transaction", {
    id: "tx-exp-1",
    categoryId: null,
  });
  assert.equal(clearUpdateCat.isError, true);
  assert.equal(clearUpdateCat.structuredContent.error, "category_required");

  // 12. delete_transaction rejects empty or missing id
  const badDel = await call("delete_transaction", { id: "   " });
  assert.equal(badDel.isError, true);
  assert.equal(badDel.structuredContent.error, "invalid_id");

  const missingDel = await call("delete_transaction", { id: "does-not-exist" });
  assert.equal(missingDel.isError, true);
  assert.equal(missingDel.structuredContent.error, "transaction_not_found");

  // 13. merge_transactions validations
  const mergeDup = await call("merge_transactions", {
    transactionIds: ["tx-exp-1", "tx-exp-1"],
  });
  assert.equal(mergeDup.isError, true);
  assert.equal(mergeDup.structuredContent.error, "duplicate_transaction_ids");

  const mergeAccMismatch = await call("merge_transactions", {
    transactionIds: ["tx-exp-1", "tx-other-acc"],
  });
  assert.equal(mergeAccMismatch.isError, true);
  assert.equal(mergeAccMismatch.structuredContent.error, "merge_account_mismatch");

  const mergeXfer = await call("merge_transactions", {
    transactionIds: ["tx-exp-1", "tx-xfer"],
  });
  assert.equal(mergeXfer.isError, true);
  assert.equal(mergeXfer.structuredContent.error, "merge_type_not_allowed");

  const mergePlan = await call("merge_transactions", {
    transactionIds: ["tx-exp-1", "tx-plan"],
  });
  assert.equal(mergePlan.isError, true);
  assert.equal(mergePlan.structuredContent.error, "merge_status_not_allowed");

  const mergeZero = await call("merge_transactions", {
    transactionIds: ["tx-exp-1", "tx-inc-1"],
  });
  assert.equal(mergeZero.isError, true);
  assert.equal(mergeZero.structuredContent.error, "merge_zero_amount");

  const mergeBadCat = await call("merge_transactions", {
    transactionIds: ["tx-exp-1", "tx-exp-2"],
    categoryId: "cat-sal",
  });
  assert.equal(mergeBadCat.isError, true);
  assert.equal(mergeBadCat.structuredContent.error, "category_kind_mismatch");

  // 14. Valid merge via REST route sums amounts, deduplicates tags, preserves category, replaces originals
  const mergeOk = await handleRestApiRequest(
    {
      method: "POST",
      path: "/v1/transactions/merge",
      query: {},
      body: {
        transactionIds: ["tx-exp-1", "tx-exp-2"],
        name: "Combined Coffee",
      },
    },
    gateway,
    auth,
  );
  assert.equal(mergeOk.status, 200);
  assert.equal(mergeOk.body.transaction.type, "expense");
  assert.equal(mergeOk.body.transaction.amountMinor, 2000);
  assert.equal(mergeOk.body.transaction.categoryId, "cat-food");
  assert.equal(mergeOk.body.transaction.name, "Combined Coffee");
  assert.deepEqual(mergeOk.body.transaction.tags, ["morning", "cafe"]);
  const afterSnap = gateway.getCurrentSnapshot();
  assert.equal(afterSnap.transactions.some((t) => t.id === "tx-exp-1"), false);
  assert.equal(afterSnap.transactions.some((t) => t.id === "tx-exp-2"), false);
});

test("BDD: idempotency, bulk create, planned occurrences, exists check, match_account, capture candidates, and read-only scope guard", async () => {
  const { MCP_TOOLS } = await import("../lib/src/mcp-server.js");
  const baseSnap = decodeSnapshot({
    preferences: { baseCurrency: "INR", displayCurrency: "INR" },
    accounts: [
      {
        id: "acc-hdfc",
        name: "HDFC Savings",
        type: "bank",
        currency: "INR",
        openingBalance: { amountMinor: 500000, currency: "INR" },
        accountLast4: "4321",
        encryptedDetails: { accountNumber: "SECRET-CIPHERTEXT" },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 0,
      },
      {
        id: "acc-card",
        name: "ICICI Coral",
        type: "credit_card",
        currency: "INR",
        openingBalance: { amountMinor: 0, currency: "INR" },
        cardLast4: "8899",
        encryptedDetails: { cardNumber: "SECRET-CARD-CIPHERTEXT" },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 1,
      },
    ],
    categories: [
      { id: "cat-food", name: "Food", kind: "expense", isArchived: false, sortOrder: 0 },
      { id: "cat-rent", name: "Rent", kind: "expense", isArchived: false, sortOrder: 1 },
    ],
    transactions: [
      {
        id: "plan-rent",
        type: "expense",
        status: "scheduled",
        accountId: "acc-hdfc",
        categoryId: "cat-rent",
        amount: { amountMinor: 1500000, currency: "INR" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
        name: "Monthly Rent",
      },
    ],
    captureCandidates: [
      {
        id: "cap-1",
        status: "pending",
        source: "sms",
        merchant: "Swiggy",
        amountMinor: 45000,
        currency: "INR",
        accountHint: "4321",
        rawText: "Spent Rs 450 at Swiggy on XX4321",
        pairedCandidateId: "cap-3",
      },
      {
        id: "cap-3",
        status: "pending",
        source: "notification",
        merchant: "Swiggy credit leg",
        amountMinor: 45000,
        pairedCandidateId: "cap-1",
      },
      {
        id: "cap-4",
        status: "rejected",
        source: "sms",
        merchant: "Already dismissed",
        amountMinor: 2000,
      },
      {
        id: "cap-2",
        status: "approved",
        source: "sms",
        merchant: "Old Alert",
        amountMinor: 1000,
      },
    ],
  });

  const gateway = createMemoryGateway(baseSnap);
  const readAuth = {
    token: {
      id: "tok-read",
      uid: "u1",
      name: "Read Only",
      tokenHash: "0".repeat(64),
      tokenPrefix: "1w_mcp_read...",
      scope: "read",
      createdAtMs: Date.now(),
      expiresAtMs: null,
      revokedAtMs: null,
      lastUsedAtMs: null,
      usageCount: 0,
    },
  };
  const writeAuth = {
    token: { ...readAuth.token, id: "tok-write", scope: "write" },
  };
  const callAs = async (authCtx, name, args) => {
    const res = await handleJsonRpcMessage(
      { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } },
      gateway,
      authCtx,
    );
    return res.result;
  };

  // 1. Read-only token must be rejected on EVERY write tool
  const writeTools = MCP_TOOLS.filter((t) => t.scope === "write");
  assert.ok(writeTools.length >= 8);
  for (const t of writeTools) {
    const blocked = await callAs(readAuth, t.name, {});
    assert.equal(blocked.isError, true, `Read-only token must not run ${t.name}`);
    assert.equal(blocked.structuredContent.error, "insufficient_scope");
  }

  // 2. Idempotency key prevents duplicate creation on create_transaction
  const first = await callAs(writeAuth, "create_transaction", {
    type: "expense",
    accountId: "acc-hdfc",
    categoryId: "cat-food",
    amountMinor: 50000,
    occurredAt: "2026-12-24T10:00:00.000Z",
    idempotencyKey: "sms-evt-2026-12-24-001",
    name: "Dinner",
  });
  assert.equal(first.isError, undefined);
  assert.equal(first.structuredContent.duplicate, false);
  const firstId = first.structuredContent.transaction.id;

  const second = await callAs(writeAuth, "create_transaction", {
    type: "expense",
    accountId: "acc-hdfc",
    categoryId: "cat-food",
    amountMinor: 50000,
    occurredAt: "2026-12-24T10:00:00.000Z",
    idempotencyKey: "sms-evt-2026-12-24-001",
    name: "Dinner",
  });
  assert.equal(second.isError, undefined);
  assert.equal(second.structuredContent.duplicate, true);
  assert.equal(second.structuredContent.transaction.id, firstId);

  // 3. Adjustment may stay category-less
  const adj = await callAs(writeAuth, "create_transaction", {
    type: "adjustment",
    accountId: "acc-hdfc",
    amountMinor: -2500,
    name: "Rounding fix",
  });
  assert.equal(adj.isError, undefined);
  assert.equal(adj.structuredContent.transaction.categoryId, null);

  // 4. check_transaction_exists finds matching record within date window
  const existsYes = await callAs(readAuth, "check_transaction_exists", {
    accountId: "acc-hdfc",
    amountMinor: 50000,
    occurredAt: "2026-12-24T12:00:00.000Z",
    windowHours: 6,
  });
  assert.equal(existsYes.structuredContent.exists, true);
  assert.equal(existsYes.structuredContent.count, 1);

  const existsNo = await callAs(readAuth, "check_transaction_exists", {
    accountId: "acc-hdfc",
    amountMinor: 50000,
    occurredAt: "2026-12-10T12:00:00.000Z",
    windowHours: 6,
  });
  assert.equal(existsNo.structuredContent.exists, false);

  // 5. record_planned_payment_occurrence creates linked tx, advances schedule, and deduplicates
  const occ1 = await callAs(writeAuth, "record_planned_payment_occurrence", {
    planId: "plan-rent",
  });
  assert.equal(occ1.isError, undefined);
  assert.equal(occ1.structuredContent.duplicate, false);
  assert.equal(occ1.structuredContent.occurrence.originalTransactionId, "plan-rent");
  assert.equal(occ1.structuredContent.occurrence.status, "cleared");
  assert.equal(
    occ1.structuredContent.plan.occurredAt.slice(0, 10),
    "2027-01-01",
  );

  const occDup = await callAs(writeAuth, "record_planned_payment_occurrence", {
    planId: "plan-rent",
    occurredAt: "2026-12-01T00:00:00.000Z",
  });
  assert.equal(occDup.structuredContent.duplicate, true);
  assert.equal(
    occDup.structuredContent.occurrence.id,
    occ1.structuredContent.occurrence.id,
  );

  // 6. Bulk create_transactions handles created, duplicate (intra-batch), and invalid items
  const bulk = await callAs(writeAuth, "create_transactions", {
    items: [
      {
        type: "expense",
        accountId: "acc-hdfc",
        categoryId: "cat-food",
        amountMinor: 12000,
        idempotencyKey: "bulk-1",
      },
      {
        type: "expense",
        accountId: "acc-hdfc",
        categoryId: "cat-food",
        amountMinor: 12000,
        idempotencyKey: "bulk-1",
      },
      {
        type: "expense",
        accountId: "acc-hdfc",
        amountMinor: 9000,
        // missing categoryId -> error
      },
    ],
  });
  assert.equal(bulk.structuredContent.createdCount, 1);
  assert.equal(bulk.structuredContent.duplicateCount, 1);
  assert.equal(bulk.structuredContent.errorCount, 1);

  // 7. match_account matches by last4 without exposing encryptedDetails
  const matched = await callAs(readAuth, "match_account", {
    last4: "XX8899",
    institution: "ICICI",
  });
  assert.equal(matched.structuredContent.matched, true);
  assert.equal(matched.structuredContent.matches[0].id, "acc-card");
  assert.equal(matched.structuredContent.matches[0].matchField, "cardLast4");
  assert.equal(matched.structuredContent.matches[0].encryptedDetails, undefined);
  assert.equal(
    JSON.stringify(matched.structuredContent).includes("SECRET-CARD-CIPHERTEXT"),
    false,
  );

  // 8. list_capture_candidates returns open pending notifications by default
  const pendingCaps = await callAs(readAuth, "list_capture_candidates", {});
  assert.equal(pendingCaps.structuredContent.count, 2);
  assert.equal(pendingCaps.structuredContent.captureCandidates[0].id, "cap-1");

  // 9. dismiss_capture_candidates rejects pending + paired, is idempotent,
  //    never touches approved, and reports unknown IDs per item
  const dismissed = await callAs(writeAuth, "dismiss_capture_candidates", {
    candidateIds: ["cap-1", "cap-2", "cap-4", "cap-missing"],
  });
  assert.equal(dismissed.isError, undefined);
  assert.equal(dismissed.structuredContent.dismissedCount, 2); // cap-1 + paired cap-3
  assert.equal(dismissed.structuredContent.alreadyDismissedCount, 1); // cap-4
  const byId = Object.fromEntries(
    dismissed.structuredContent.results.map((r) => [r.id, r.status]),
  );
  assert.equal(byId["cap-1"], "dismissed");
  assert.equal(byId["cap-3"], "dismissed");
  assert.equal(byId["cap-2"], "not_pending");
  assert.equal(byId["cap-4"], "already_dismissed");
  assert.equal(byId["cap-missing"], "not_found");
  const afterDismiss = await callAs(readAuth, "list_capture_candidates", {});
  assert.equal(afterDismiss.structuredContent.count, 0);
  const allCaps = await callAs(readAuth, "list_capture_candidates", { status: "all" });
  const statusById = Object.fromEntries(
    allCaps.structuredContent.captureCandidates.map((c) => [c.id, c.status]),
  );
  assert.equal(statusById["cap-1"], "rejected");
  assert.equal(statusById["cap-3"], "rejected");
  assert.equal(statusById["cap-2"], "approved");
  const dismissedAgain = await callAs(writeAuth, "dismiss_capture_candidates", {
    candidateIds: ["cap-1"],
  });
  assert.equal(dismissedAgain.structuredContent.dismissedCount, 0);
  assert.equal(dismissedAgain.structuredContent.alreadyDismissedCount, 2); // cap-1 + paired cap-3
  const emptyDismiss = await callAs(writeAuth, "dismiss_capture_candidates", {
    candidateIds: [],
  });
  assert.equal(emptyDismiss.isError, true);
});

test("BDD: ALL mutating REST routes reject read-only tokens with HTTP 403 insufficient_scope", async () => {
  const gateway = createMemoryGateway(sampleSnapshot());
  const readAuth = {
    token: {
      id: "tok-read",
      uid: "u1",
      name: "Read Only",
      tokenHash: "0".repeat(64),
      tokenPrefix: "1w_mcp_read...",
      scope: "read",
      createdAtMs: Date.now(),
      expiresAtMs: null,
      revokedAtMs: null,
      lastUsedAtMs: null,
      usageCount: 0,
    },
  };
  const mutatingRoutes = [
    { method: "POST", path: "/v1/accounts", body: { name: "X", type: "bank" } },
    { method: "PATCH", path: "/v1/accounts/acc-bank", body: { name: "Y" } },
    { method: "POST", path: "/v1/transactions/bulk", body: { items: [] } },
    { method: "POST", path: "/v1/plans/tx-emi/record", body: {} },
    { method: "POST", path: "/v1/transactions", body: { type: "expense", accountId: "acc-bank", amountMinor: 100 } },
    { method: "POST", path: "/v1/transactions/merge", body: { transactionIds: ["a", "b"] } },
    { method: "POST", path: "/v1/capture-candidates/dismiss", body: { candidateIds: ["cap-1"] } },
    { method: "PATCH", path: "/v1/transactions/tx-1", body: { name: "Edit" } },
    { method: "DELETE", path: "/v1/transactions/tx-1" },
    { method: "POST", path: "/v1/plans", body: { type: "expense", accountId: "acc-bank", amountMinor: 100, recurrenceFrequency: "monthly" } },
    { method: "POST", path: "/v1/loans/acc-loan/repayments", body: { amountMinor: 100 } },
  ];
  for (const route of mutatingRoutes) {
    const res = await handleRestApiRequest(
      { method: route.method, path: route.path, query: {}, body: route.body },
      gateway,
      readAuth,
    );
    assert.equal(res.status, 403, `${route.method} ${route.path} must return 403 for read-only token`);
    assert.equal(res.body.error, "insufficient_scope");
  }
});

test("BDD: GET /v1/accounts/match, Flutter CaptureCandidate schema, hideInterestInLedger default, isHiddenInterest, existingLoanEmi, and encryptedDetails preservation", async () => {
  const {
    MAX_UNCOMPRESSED_SNAPSHOT_BYTES,
    buildSanitizedUserDocument,
    existingLoanEmi,
    isHiddenInterest,
  } = await import("../lib/src/wallet-snapshot.js");
  const { gzipSync } = await import("node:zlib");

  const snap = decodeSnapshot({
    preferences: {
      baseCurrency: "USD",
      displayCurrency: "USD",
      homeWidgetSizes: JSON.parse('{"w1":"large","__proto__":"evil"}'),
      ...JSON.parse('{"constructor":"bad","prototype":"bad"}'),
    },
    accounts: [
      {
        id: "acc-bank",
        name: "Checking",
        type: "bank",
        currency: "USD",
        accountLast4: "4321",
        openingBalance: { amountMinor: 100000, currency: "USD" },
        encryptedDetails: {
          accountNumber: "cipher-1",
          version: 2,
          active: true,
          nested: { iv: "abc" },
        },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 0,
      },
      {
        id: "acc-loan-default",
        name: "Default Hide Loan",
        type: "loan",
        currency: "USD",
        openingBalance: { amountMinor: -50000, currency: "USD" },
        loanDetails: {
          loanKind: "borrowed",
          principal: { amountMinor: 50000, currency: "USD" },
          // hideInterestInLedger omitted -> must default to true!
        },
        isArchived: false,
        isDeleted: false,
        sortOrder: 1,
      },
      {
        id: "acc-loan-visible",
        name: "Visible Interest Loan",
        type: "loan",
        currency: "USD",
        openingBalance: { amountMinor: -50000, currency: "USD" },
        loanDetails: {
          loanKind: "borrowed",
          principal: { amountMinor: 50000, currency: "USD" },
          hideInterestInLedger: false,
        },
        isArchived: false,
        isDeleted: false,
        sortOrder: 2,
      },
      {
        id: "acc-deleted-src",
        name: "Deleted Source",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 0, currency: "USD" },
        isArchived: false,
        isDeleted: true,
        sortOrder: 3,
      },
    ],
    transactions: [
      {
        id: "tx-int-counter-default",
        type: "interest_out",
        status: "cleared",
        accountId: "acc-bank",
        counterAccountId: "acc-loan-default",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
      },
      {
        id: "tx-int-counter-visible",
        type: "interest_out",
        status: "cleared",
        accountId: "acc-bank",
        counterAccountId: "acc-loan-visible",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
      },
      // Later EMI listed BEFORE earlier EMI, plus an earlier EMI tied to a deleted account (hidden).
      {
        id: "emi-later",
        type: "loan_repayment",
        status: "scheduled",
        accountId: "acc-bank",
        counterAccountId: "acc-loan-default",
        amount: { amountMinor: 1000, currency: "USD" },
        occurredAt: "2027-03-01T00:00:00.000Z",
      },
      {
        id: "emi-hidden-earliest",
        type: "loan_repayment",
        status: "paused",
        accountId: "acc-deleted-src",
        counterAccountId: "acc-loan-default",
        amount: { amountMinor: 1000, currency: "USD" },
        occurredAt: "2027-01-01T00:00:00.000Z",
      },
      {
        id: "emi-scheduled-earlier",
        type: "loan_repayment",
        status: "scheduled",
        accountId: "acc-bank",
        counterAccountId: "acc-loan-default",
        amount: { amountMinor: 1000, currency: "USD" },
        occurredAt: "2027-02-01T00:00:00.000Z",
      },
    ],
    captureCandidates: [
      {
        id: "cap-flutter",
        source: "notification",
        status: "pending",
        createdAt: "2026-12-24T08:30:00.000Z",
        rawText: "Paid $42.50 at Whole Foods",
        parsedAmount: { amountMinor: 4250, currency: "USD" },
        amountMinor: 9999, // legacy flat value should lose to canonical parsedAmount
        currency: "EUR",
        merchant: "Whole Foods",
        transactionType: "expense",
        type: "income", // legacy flat value should lose to canonical transactionType
        suggestedAccountId: "acc-bank",
        accountId: "acc-wrong",
        suggestedCounterAccountId: null,
        pairedCandidateId: "cap-pair-1",
        suggestedCategoryId: "cat-food",
        suggestedCategoryConfidence: 0.92,
        suggestedCategoryReason: "merchant_history",
      },
    ],
  });

  // Prototype safety
  assert.equal(({}).polluted, undefined);
  assert.equal(Object.prototype.hasOwnProperty.call(snap.preferences.homeWidgetSizes, "__proto__"), false);

  // encryptedDetails preserves non-string values verbatim across roundtrip
  const rt = decodeChunkedSnapshot(encodeChunkedSnapshot(snap));
  assert.deepEqual(rt.accounts[0].encryptedDetails, {
    accountNumber: "cipher-1",
    version: 2,
    active: true,
    nested: { iv: "abc" },
  });

  // hideInterestInLedger defaults to true
  assert.equal(rt.accounts[1].loanDetails.hideInterestInLedger, true);
  assert.equal(isHiddenInterest(rt, rt.transactions[0]), true);
  assert.equal(isHiddenInterest(rt, rt.transactions[1]), false);

  // existingLoanEmi returns earliest occurredAt and honors includeHidden (matches Dart ledger_selectors.dart)
  assert.equal(existingLoanEmi(rt, "acc-loan-default", false)?.id, "emi-scheduled-earlier");
  assert.equal(existingLoanEmi(rt, "acc-loan-default", true)?.id, "emi-hidden-earliest");

  // GET /v1/accounts/match not shadowed
  const gateway = createMemoryGateway(rt);
  const readAuth = {
    token: {
      id: "tok-read",
      uid: "u1",
      name: "R",
      tokenHash: "0".repeat(64),
      tokenPrefix: "1w_mcp_...",
      scope: "read",
      createdAtMs: 0,
      expiresAtMs: null,
      revokedAtMs: null,
      lastUsedAtMs: null,
      usageCount: 0,
    },
  };
  const matchRes = await handleRestApiRequest(
    { method: "GET", path: "/v1/accounts/match", query: { last4: "4321" }, body: undefined },
    gateway,
    readAuth,
  );
  assert.equal(matchRes.status, 200);
  assert.equal(matchRes.body.matched, true);
  assert.equal(matchRes.body.matches[0].id, "acc-bank");

  // CaptureCandidate Flutter canonical schema takes priority over legacy fields
  const capRes = await handleRestApiRequest(
    { method: "GET", path: "/v1/capture-candidates", query: {}, body: undefined },
    gateway,
    readAuth,
  );
  assert.equal(capRes.status, 200);
  const cap = capRes.body.captureCandidates[0];
  assert.equal(cap.id, "cap-flutter");
  assert.deepEqual(cap.parsedAmount, { amountMinor: 4250, currency: "USD" });
  assert.equal(cap.amountMinor, 4250);
  assert.equal(cap.currency, "USD");
  assert.equal(cap.transactionType, "expense");
  assert.equal(cap.suggestedAccountId, "acc-bank");
  assert.equal(cap.pairedCandidateId, "cap-pair-1");
  assert.equal(cap.suggestedCategoryId, "cat-food");
  assert.equal(cap.suggestedCategoryConfidence, 0.92);
  assert.equal(cap.suggestedCategoryReason, "merchant_history");
  assert.equal(cap.createdAt, "2026-12-24T08:30:00.000Z");
  assert.equal(cap.hasRawText, true);
  assert.equal("rawText" in cap, false, "raw message text must not reach MCP clients");
  assert.equal("rawPreview" in cap, false);

  // buildSanitizedUserDocument validates createdAt and forces authProvider='google'
  const badMetaDoc = buildSanitizedUserDocument({
    liveData: { email: "a@b.test", authProvider: "password", createdAt: "not-a-timestamp" },
    updatedAt: { seconds: 100, nanoseconds: 0 },
    deviceId: "dev",
    cloudRevision: 2,
  });
  assert.equal(badMetaDoc.authProvider, "google");
  assert.equal("createdAt" in badMetaDoc, false);

  const goodTs = { toMillis: () => 1000, seconds: 1, nanoseconds: 0 };
  const goodMetaDoc = buildSanitizedUserDocument({
    liveData: { email: "a@b.test", authProvider: "google", createdAt: goodTs },
    updatedAt: { seconds: 100, nanoseconds: 0 },
    deviceId: "dev",
    cloudRevision: 3,
  });
  assert.equal(goodMetaDoc.createdAt, goodTs);

  // gunzip maxOutputLength defense-in-depth rejects oversized payload cleanly
  const hugeCompressed = gzipSync(Buffer.alloc(MAX_UNCOMPRESSED_SNAPSHOT_BYTES + 1024));
  assert.throws(
    () => decodeChunkedSnapshot([hugeCompressed]),
    (err) => err.code === "snapshot_too_large",
  );
});

test("BDD: bulk unknown fields, planned payment edge cases, merge void/finished/maxItems, idempotency conflicts, check_transaction_exists, query params & strict booleans", async () => {
  const { MCP_TOOLS } = await import("../lib/src/mcp-server.js");
  const snap = decodeSnapshot({
    preferences: { baseCurrency: "USD", displayCurrency: "USD" },
    accounts: [
      { id: "acc-usd", name: "USD Bank", type: "bank", currency: "USD", openingBalance: { amountMinor: 100000, currency: "USD" } },
      { id: "acc-usd2", name: "USD Savings", type: "bank", currency: "USD", openingBalance: { amountMinor: 50000, currency: "USD" } },
      { id: "acc-eur", name: "EUR Bank", type: "bank", currency: "EUR", openingBalance: { amountMinor: 50000, currency: "EUR" } },
      { id: "acc-arch", name: "Archived Bank", type: "bank", currency: "USD", isArchived: true, openingBalance: { amountMinor: 0, currency: "USD" } },
      { id: "acc-del", name: "Deleted Bank", type: "bank", currency: "USD", isDeleted: true, openingBalance: { amountMinor: 0, currency: "USD" } },
    ],
    categories: [
      { id: "cat-exp", name: "Food", kind: "expense", isArchived: false },
      { id: "cat-arch", name: "Old Cat", kind: "expense", isArchived: true },
    ],
    transactions: [
      {
        id: "plan-fx",
        type: "transfer",
        status: "scheduled",
        accountId: "acc-usd",
        counterAccountId: "acc-eur",
        amount: { amountMinor: 1000, currency: "USD" },
        counterAmount: { amountMinor: 900, currency: "EUR" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
      },
      {
        id: "plan-same-no-counter",
        type: "transfer",
        status: "scheduled",
        accountId: "acc-usd",
        counterAccountId: "acc-usd2",
        amount: { amountMinor: 1000, currency: "USD" },
        counterAmount: null,
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
      },
      {
        id: "plan-exp",
        type: "expense",
        status: "scheduled",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
        recurrenceLimit: 2,
      },
      // Inactive linked transactions must NOT count toward recurrenceLimit!
      {
        id: "plan-exp-void",
        type: "expense",
        status: "void",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-11-01T00:00:00.000Z",
        originalTransactionId: "plan-exp",
        externalRef: "plan:plan-exp:2026-11-01",
      },
      {
        id: "plan-exp-sched",
        type: "expense",
        status: "scheduled",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-11-15T00:00:00.000Z",
        originalTransactionId: "plan-exp",
      },
      {
        id: "plan-bad-acc",
        type: "expense",
        status: "scheduled",
        accountId: "acc-arch",
        categoryId: "cat-exp",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
      },
      {
        id: "plan-bad-counter",
        type: "transfer",
        status: "scheduled",
        accountId: "acc-usd",
        counterAccountId: "acc-del",
        amount: { amountMinor: 500, currency: "USD" },
        counterAmount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
      },
      {
        id: "plan-bad-cat",
        type: "expense",
        status: "scheduled",
        accountId: "acc-usd",
        categoryId: "cat-arch",
        amount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        recurrenceFrequency: "monthly",
        recurrenceInterval: 1,
      },
      {
        id: "tx-finished",
        type: "expense",
        status: "finished",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 777, currency: "USD" },
        occurredAt: "2026-12-10T00:00:00.000Z",
      },
      {
        id: "tx-void",
        type: "expense",
        status: "void",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 888, currency: "USD" },
        occurredAt: "2026-12-10T00:00:00.000Z",
        externalRef: "reusable-void-key",
      },
      {
        id: "tx-xfer-null-counter",
        type: "transfer",
        status: "cleared",
        accountId: "acc-usd",
        counterAccountId: "acc-usd2",
        amount: { amountMinor: 3333, currency: "USD" },
        counterAmount: null,
        occurredAt: "2026-12-12T00:00:00.000Z",
      },
      {
        id: "tx-merge-1",
        type: "expense",
        status: "cleared",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 400, currency: "USD" },
        occurredAt: "2026-12-13T00:00:00.000Z",
        externalRef: "ref-shared",
        originalTransactionId: "orig-a",
      },
      {
        id: "tx-merge-2",
        type: "expense",
        status: "cleared",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amount: { amountMinor: 600, currency: "USD" },
        occurredAt: "2026-12-14T00:00:00.000Z",
        externalRef: "ref-shared",
        originalTransactionId: "orig-b",
      },
    ],
  });
  const gateway = createMemoryGateway(snap);
  const auth = {
    token: {
      id: "tok-write",
      uid: "u1",
      name: "W",
      tokenHash: "b".repeat(64),
      tokenPrefix: "1w_mcp_...",
      scope: "write",
      createdAtMs: 0,
      expiresAtMs: null,
      revokedAtMs: null,
      lastUsedAtMs: null,
      usageCount: 0,
    },
  };
  const call = (name, args) =>
    handleJsonRpcMessage(
      { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } },
      gateway,
      auth,
    ).then((r) => r.result);

  // 1. Bulk create_transactions rejects unknown & dangerous fields (non-atomic and atomic)
  const dangerousItem = JSON.parse(
    '{"type":"expense","accountId":"acc-usd","categoryId":"cat-exp","amountMinor":100,"__proto__":{"polluted":true}}',
  );
  const bulkNonAtomic = await call("create_transactions", {
    items: [
      { type: "expense", accountId: "acc-usd", categoryId: "cat-exp", amountMinor: 100, bogusField: 1 },
      dangerousItem,
    ],
  });
  assert.equal(bulkNonAtomic.structuredContent.createdCount, 0);
  assert.equal(bulkNonAtomic.structuredContent.errorCount, 2);
  assert.equal(bulkNonAtomic.structuredContent.results[0].error, "unknown_fields");
  assert.equal(bulkNonAtomic.structuredContent.results[1].error, "unknown_fields");

  const bulkAtomic = await call("create_transactions", {
    atomic: true,
    items: [
      { type: "expense", accountId: "acc-usd", categoryId: "cat-exp", amountMinor: 100 },
      { type: "expense", accountId: "acc-usd", categoryId: "cat-exp", amountMinor: 200, extra: true },
    ],
  });
  assert.equal(bulkAtomic.isError, true);
  assert.equal(bulkAtomic.structuredContent.error, "unknown_fields");

  const bulkBadBool = await call("create_transactions", {
    atomic: "false",
    items: [{ type: "expense", accountId: "acc-usd", categoryId: "cat-exp", amountMinor: 100 }],
  });
  assert.equal(bulkBadBool.isError, true);
  assert.equal(bulkBadBool.structuredContent.error, "invalid_boolean");

  // 2. create_transaction idempotency ignores void, rejects incompatible reuse, strict types
  const reuseVoid = await call("create_transaction", {
    type: "expense",
    accountId: "acc-usd",
    categoryId: "cat-exp",
    amountMinor: 888,
    idempotencyKey: "reusable-void-key",
  });
  assert.equal(reuseVoid.isError, undefined);
  assert.equal(reuseVoid.structuredContent.duplicate, false);

  const conflictRest = await handleRestApiRequest(
    {
      method: "POST",
      path: "/v1/transactions",
      query: {},
      body: {
        type: "expense",
        accountId: "acc-usd",
        categoryId: "cat-exp",
        amountMinor: 999, // differs from 888!
        idempotencyKey: "reusable-void-key",
      },
    },
    gateway,
    auth,
  );
  assert.equal(conflictRest.status, 409);
  assert.equal(conflictRest.body.error, "idempotency_conflict");

  assert.equal(
    (await call("create_transaction", { type: "expense", status: 123, accountId: "acc-usd", categoryId: "cat-exp", amountMinor: 100 })).structuredContent.error,
    "invalid_status",
  );
  assert.equal(
    (await call("create_transaction", { type: "expense", accountId: "acc-usd", categoryId: "cat-exp", amountMinor: 100, isReimbursable: "false" })).structuredContent.error,
    "invalid_boolean",
  );

  // 3. record_planned_payment_occurrence edge cases
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-bad-acc" })).structuredContent.error, "account_archived");
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-bad-counter" })).structuredContent.error, "counter_account_not_found");
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-bad-cat" })).structuredContent.error, "category_archived");
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-exp", counterAmountMinor: 500 })).structuredContent.error, "counter_amount_not_allowed");
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-same-no-counter", counterAmountMinor: 1000 })).structuredContent.error, "counter_amount_not_allowed");
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-fx", amountMinor: 2000 })).structuredContent.error, "counter_amount_required");
  assert.equal((await call("record_planned_payment_occurrence", { planId: "plan-exp", advanceSchedule: "false" })).structuredContent.error, "invalid_boolean");

  const fxOverrideOk = await call("record_planned_payment_occurrence", {
    planId: "plan-fx",
    amountMinor: 2000,
    counterAmountMinor: 1840,
  });
  assert.equal(fxOverrideOk.isError, undefined);
  assert.equal(fxOverrideOk.structuredContent.occurrence.fxRate, 0.92);

  // recurrenceLimit=2 ignores void & scheduled linked txs: first real occurrence keeps plan scheduled!
  const occ1 = await call("record_planned_payment_occurrence", { planId: "plan-exp" });
  assert.equal(occ1.structuredContent.plan.status, "scheduled");
  assert.equal(occ1.structuredContent.plan.occurredAt.slice(0, 10), "2027-01-01");
  // Conflicting idempotencyKey reuse throws idempotency_conflict
  const occConflict = await call("record_planned_payment_occurrence", {
    planId: "plan-exp",
    occurredAt: "2026-12-01T00:00:00.000Z",
    amountMinor: 999,
  });
  assert.equal(occConflict.structuredContent.error, "idempotency_conflict");
  // Second real occurrence finishes the plan!
  const occ2 = await call("record_planned_payment_occurrence", { planId: "plan-exp" });
  assert.equal(occ2.structuredContent.plan.status, "finished");

  // 4. merge_transactions rejects void/finished, enforces maxItems=50, preserves unambiguous refs
  const mergeTool = MCP_TOOLS.find((t) => t.name === "merge_transactions");
  assert.equal(mergeTool.inputSchema.properties.transactionIds.maxItems, 50);
  assert.equal(
    (await call("merge_transactions", { transactionIds: ["tx-merge-1", "tx-void"] })).structuredContent.error,
    "merge_status_not_allowed",
  );
  assert.equal(
    (await call("merge_transactions", { transactionIds: ["tx-merge-1", "tx-finished"] })).structuredContent.error,
    "merge_status_not_allowed",
  );
  assert.equal(
    (await call("merge_transactions", { transactionIds: Array.from({ length: 51 }, (_, i) => `t${i}`) })).structuredContent.error,
    "too_many_transactions",
  );
  const mergeOk = await call("merge_transactions", { transactionIds: ["tx-merge-1", "tx-merge-2"] });
  assert.equal(mergeOk.isError, undefined);
  assert.equal(mergeOk.structuredContent.transaction.externalRef, "ref-shared");
  assert.equal(mergeOk.structuredContent.transaction.originalTransactionId, null);

  // 5. check_transaction_exists excludes finished, rejects negative amount, matches counterAccountId with null counterAmount
  assert.equal((await call("check_transaction_exists", { accountId: "acc-usd", amountMinor: 777 })).structuredContent.exists, false);
  assert.equal((await call("check_transaction_exists", { accountId: "acc-usd", amountMinor: -100 })).structuredContent.error, "invalid_amount");
  assert.equal((await call("check_transaction_exists", { accountId: "acc-usd", amountMinor: 100, startDate: "bad-date" })).structuredContent.error, "invalid_date");
  assert.equal((await call("check_transaction_exists", { accountId: "acc-usd2", amountMinor: 3333 })).structuredContent.exists, true);

  // 6. REST query validation & malformed/traversal path IDs return 400
  const badQueries = [
    { method: "GET", path: "/v1/summary", query: { days: "NaN" } },
    { method: "GET", path: "/v1/summary", query: { days: "0" } },
    { method: "GET", path: "/v1/transactions", query: { limit: "abc" } },
    { method: "GET", path: "/v1/transactions", query: { offset: "-1" } },
    { method: "GET", path: "/v1/transactions", query: { startDate: "not-a-date" } },
    { method: "GET", path: "/v1/accounts", query: { includeArchived: "maybe" } },
    { method: "GET", path: "/v1/plans", query: { includePaused: "1" } },
    { method: "GET", path: "/v1/loans", query: { includeClosed: "yes" } },
    { method: "GET", path: "/v1/categories", query: { includeArchived: "nope" } },
    { method: "GET", path: "/v1/capture-candidates", query: { limit: "abc" } },
    { method: "GET", path: "/v1/accounts/acc-usd", query: { recentLimit: "abc" } },
    { method: "GET", path: "/v1/accounts/%ZZ", query: {} },
    { method: "GET", path: "/v1/accounts/a%2Fb", query: {} },
    { method: "DELETE", path: "/v1/transactions/..%2Fx", query: {} },
    { method: "POST", path: "/v1/plans/%ZZ/record", query: {} },
    { method: "POST", path: "/v1/loans/%ZZ/repayments", query: {} },
  ];
  for (const q of badQueries) {
    const r = await handleRestApiRequest({ ...q, body: undefined }, gateway, auth);
    assert.equal(r.status, 400, `Expected 400 for ${q.method} ${q.path} ${JSON.stringify(q.query)}, got ${r.status}`);
  }

  // Direct tool strict boolean checks
  assert.equal((await call("list_accounts", { includeArchived: "false" })).structuredContent.error, "invalid_boolean");
  assert.equal((await call("update_account", { id: "acc-usd", isArchived: "false" })).structuredContent.error, "invalid_boolean");
  assert.equal((await call("create_account", { name: "X", type: "bank", showOnHome: "false" })).structuredContent.error, "invalid_boolean");
});

test("BDD: FirestoreTokenStore uses transactions, chunks >500 deletes, awaits telemetry, and FirestoreWalletGateway prunes non-contiguous orphan chunks", async () => {
  const {
    FirestoreTokenStore,
    FirestoreWalletGateway,
    computeStaleChunkIds,
  } = await import("../lib/src/mcp-firestore.js");
  const { Timestamp } = await import("firebase-admin/firestore");

  assert.deepEqual(
    computeStaleChunkIds({ chunkCount: 2, existingChunkIds: ["chunk_0", "chunk_5"] }, 1),
    ["chunk_5"],
  );
  assert.deepEqual(
    computeStaleChunkIds({ chunkCount: 3, existingChunkIds: ["chunk_0", "chunk_05", "chunk_1", "chunk_9"] }, 2),
    ["chunk_05", "chunk_9"],
  );

  // Minimal in-memory fake Firestore for unit testing transaction/batch/chunk logic.
  const store = new Map();
  let txCount = 0;
  let maxBatchOps = 0;
  let telemetryResolved = false;

  const makeSnap = (path) => {
    const data = store.get(path);
    return {
      id: path.split("/").pop(),
      exists: data !== undefined,
      ref: makeDocRef(path),
      data: () => data,
      get: (field) => (data ? data[field] : undefined),
    };
  };
  const makeDocRef = (path) => ({
    path,
    async get() {
      return makeSnap(path);
    },
    async set(val) {
      store.set(path, val);
    },
    async update(patch) {
      if (path.startsWith("mcpTokens/")) {
        await new Promise((r) => setTimeout(r, 10));
        telemetryResolved = true;
      }
      store.set(path, { ...(store.get(path) ?? {}), ...patch });
    },
    async delete() {
      store.delete(path);
    },
    collection(sub) {
      return makeColRef(`${path}/${sub}`);
    },
  });
  const makeColRef = (prefix) => ({
    doc: (id) => makeDocRef(`${prefix}/${id}`),
    where: (field, op, value) => ({
      async get() {
        const docs = [];
        for (const [k, v] of store.entries()) {
          if (k.startsWith(`${prefix}/`) && k.slice(prefix.length + 1).indexOf("/") === -1) {
            if (op === "==" && v[field] === value) docs.push(makeSnap(k));
          }
        }
        return { docs, empty: docs.length === 0, size: docs.length };
      },
    }),
    orderBy: (field) => ({
      async get() {
        const docs = [];
        for (const [k] of store.entries()) {
          if (k.startsWith(`${prefix}/`) && k.slice(prefix.length + 1).indexOf("/") === -1) {
            docs.push(makeSnap(k));
          }
        }
        docs.sort((a, b) => Number(a.get(field) ?? 0) - Number(b.get(field) ?? 0));
        return { docs, empty: docs.length === 0, size: docs.length };
      },
    }),
  });
  const fakeDb = {
    collection: (name) => makeColRef(name),
    batch() {
      const ops = [];
      return {
        delete(ref) {
          ops.push(() => store.delete(ref.path));
        },
        async commit() {
          maxBatchOps = Math.max(maxBatchOps, ops.length);
          for (const op of ops) op();
        },
      };
    },
    async runTransaction(fn) {
      txCount += 1;
      const writes = [];
      const tx = {
        async get(target) {
          return target.get();
        },
        create(ref, data) {
          if (store.has(ref.path)) throw new Error("already_exists");
          writes.push(() => store.set(ref.path, data));
        },
        set(ref, data) {
          writes.push(() => store.set(ref.path, data));
        },
        delete(ref) {
          writes.push(() => store.delete(ref.path));
        },
      };
      const result = await fn(tx);
      for (const w of writes) w();
      return result;
    },
  };

  // 1. createForUser runs inside runTransaction and checks tombstone atomically
  const tokenStore = new FirestoreTokenStore(fakeDb);
  store.set("accountDeletionJobs/u-del", { status: "queued" });
  await assert.rejects(
    tokenStore.createForUser("u-del", { name: "Nope", scope: "read" }),
    (err) => err.statusCode === 403 && err.code === "account_deletion_in_progress",
  );
  assert.equal(txCount, 1);

  const created = await tokenStore.createForUser("u-ok", { name: "Cli", scope: "read" });
  assert.equal(txCount, 2);

  // 2. authenticateBearer awaits telemetry update before returning
  telemetryResolved = false;
  await tokenStore.authenticateBearer(`Bearer ${created.token}`, "read");
  assert.equal(telemetryResolved, true);

  // 3. deleteAllForUser chunks >500 docs at <=450 per batch
  for (let i = 0; i < 520; i++) {
    store.set(`mcpTokens/tok_${i}`, { uid: "u-bulk", scope: "read", createdAt: Timestamp.fromMillis(i) });
  }
  maxBatchOps = 0;
  await tokenStore.deleteAllForUser("u-bulk");
  assert.ok(maxBatchOps > 0 && maxBatchOps <= 450, `Expected batch size <= 450, got ${maxBatchOps}`);
  assert.equal((await tokenStore.listForUser("u-bulk")).length, 0);

  // 4. readWallet rejects non-contiguous orphan chunks with corrupt_backup_chunks,
  //    and mutateWallet prunes stale trailing chunks when shrinking a valid backup.
  const snap = sampleSnapshot();
  const compressed = Buffer.concat(encodeChunkedSnapshot(snap).map((c) => Buffer.from(c)));
  const half = Math.floor(compressed.length / 2);
  store.set("users/u-chunk", {
    email: "u@example.test",
    authProvider: "google",
    updatedAt: Timestamp.fromMillis(1_700_000_000_000),
    cloudRevision: 1,
    lastWriterDeviceId: "phone",
  });
  store.set("users/u-chunk/wallet_backups/chunk_0", { index: 0, data: compressed.subarray(0, half) });
  store.set("users/u-chunk/wallet_backups/chunk_5", { index: 5, data: compressed.subarray(half) });

  const gw = new FirestoreWalletGateway(fakeDb);
  await assert.rejects(
    () => gw.readWallet("u-chunk"),
    (err) => err instanceof WalletValidationError && err.code === "corrupt_backup_chunks",
  );

  // Repair to contiguous chunk_0 + chunk_1, then verify mutateWallet prunes chunk_1
  store.delete("users/u-chunk/wallet_backups/chunk_5");
  store.set("users/u-chunk/wallet_backups/chunk_1", { index: 1, data: compressed.subarray(half) });
  await gw.mutateWallet("u-chunk", (current) => ({ nextSnapshot: current, result: true }));
  assert.equal(store.has("users/u-chunk/wallet_backups/chunk_0"), true);
  assert.equal(store.has("users/u-chunk/wallet_backups/chunk_1"), false);
});

test("BDD: H2 zero-amount adjustment merge, M4 planned payment duplicate guard, and M5 loan repayment fxRate", async () => {
  const base = sampleSnapshot();
  const adjSnap = {
    ...base,
    accounts: [
      {
        id: "acc-usd",
        name: "Bank USD",
        type: "bank",
        currency: "USD",
        openingBalance: { amountMinor: 10000, currency: "USD" },
        includeInTotals: true,
        isArchived: false,
        isDeleted: false,
      },
      {
        id: "acc-loan-inr",
        name: "Home Loan",
        type: "loan",
        currency: "INR",
        openingBalance: { amountMinor: 500000, currency: "INR" },
        includeInTotals: true,
        isArchived: false,
        isDeleted: false,
      },
    ],
    transactions: [
      {
        id: "adj-pos",
        type: "adjustment",
        status: "cleared",
        source: "manual",
        accountId: "acc-usd",
        amount: { amountMinor: 500, currency: "USD" },
        baseAmount: { amountMinor: 500, currency: "USD" },
        occurredAt: "2026-12-01T00:00:00.000Z",
        tags: [],
        attachments: [],
      },
      {
        id: "adj-neg",
        type: "adjustment",
        status: "cleared",
        source: "manual",
        accountId: "acc-usd",
        amount: { amountMinor: -500, currency: "USD" },
        baseAmount: { amountMinor: -500, currency: "USD" },
        occurredAt: "2026-12-02T00:00:00.000Z",
        tags: [],
        attachments: [],
      },
      {
        id: "tx-existing-ref",
        type: "expense",
        status: "cleared",
        source: "mcp",
        accountId: "acc-usd",
        categoryId: base.categories[0]?.id ?? "cat-food",
        amount: { amountMinor: 250, currency: "USD" },
        baseAmount: { amountMinor: 250, currency: "USD" },
        occurredAt: "2026-12-03T00:00:00.000Z",
        externalRef: "existing-idemp-key",
        tags: [],
        attachments: [],
      },
    ],
  };

  // H2: merging +500 and -500 adjustments must throw merge_zero_amount
  assert.throws(
    () => applyMergeTransactions(adjSnap, { transactionIds: ["adj-pos", "adj-neg"] }),
    (err) => err instanceof WalletValidationError && err.code === "merge_zero_amount",
  );

  // H2: merging +700 and -200 adjustments with positive baseAmount must compute signed baseAmount (500)
  const signedAdjSnap = {
    ...adjSnap,
    transactions: [
      {
        ...adjSnap.transactions[0],
        amount: { amountMinor: 700, currency: "USD" },
        baseAmount: { amountMinor: 700, currency: "USD" },
      },
      {
        ...adjSnap.transactions[1],
        amount: { amountMinor: -200, currency: "USD" },
        baseAmount: { amountMinor: 200, currency: "USD" },
      },
    ],
  };
  const mergedAdj = applyMergeTransactions(signedAdjSnap, {
    transactionIds: ["adj-pos", "adj-neg"],
    categoryId: adjSnap.transactions[2].categoryId,
  });
  assert.equal(mergedAdj.merged.amount.amountMinor, 500);
  assert.equal(mergedAdj.merged.baseAmount.amountMinor, 500);

  // M4: create_planned_payment rejects externalRef/idempotencyKey matching an existing transaction
  assert.throws(
    () =>
      applyCreatePlannedPayment(adjSnap, {
        type: "expense",
        accountId: "acc-usd",
        categoryId: adjSnap.transactions[2].categoryId,
        amountMinor: 250,
        idempotencyKey: "existing-idemp-key",
        recurrenceFrequency: "monthly",
      }),
    (err) =>
      err instanceof WalletValidationError &&
      err.code === "duplicate_idempotency_key",
  );

  // M5: cross-currency loan repayment computes and persists non-null fxRate
  const repay = applyRecordLoanRepayment(adjSnap, {
    loanAccountId: "acc-loan-inr",
    sourceAccountId: "acc-usd",
    amountMinor: 10000,
    counterAmountMinor: 830000,
  });
  assert.ok(
    typeof repay.repayment.fxRate === "number" && repay.repayment.fxRate > 0,
    `Expected positive fxRate, got ${repay.repayment.fxRate}`,
  );
  assert.equal(Math.round(repay.repayment.fxRate * 100) / 100, 83);
});

test("record_loan_repayment on a lent loan moves the receivable toward zero", () => {
  const base = sampleSnapshot();
  const snapshot = {
    ...base,
    transactions: [],
    accounts: [
      ...base.accounts,
      {
        ...base.accounts[1],
        id: "acc-lent",
        name: "Loan to Sam",
        openingBalance: { amountMinor: 50000, currency: "USD" },
        loanDetails: {
          ...base.accounts[1].loanDetails,
          loanKind: "lent",
          principal: { amountMinor: 50000, currency: "USD" },
        },
      },
    ],
  };
  const before = accountBalanceMap(snapshot);
  const { nextSnapshot, repayment } = applyRecordLoanRepayment(snapshot, {
    loanAccountId: "acc-lent",
    sourceAccountId: "acc-bank",
    amountMinor: 20000,
  });
  const after = accountBalanceMap(nextSnapshot);
  assert.equal(after.get("acc-lent").amountMinor, 30000);
  assert.equal(
    after.get("acc-bank").amountMinor,
    before.get("acc-bank").amountMinor + 20000,
  );
  assert.equal(repayment.type, "transfer");
  assert.equal(repayment.accountId, "acc-lent");
  assert.equal(repayment.counterAccountId, "acc-bank");
  assert.equal(isPastLoan(nextSnapshot, nextSnapshot.accounts[3]), false);
  const lentLoan = nextSnapshot.accounts[3];
  assert.equal(loanRepaidMinor(nextSnapshot, lentLoan), 20000);
  assert.equal(loanOutstandingMinor(lentLoan, after), 30000);

  const planned = {
    ...nextSnapshot,
    transactions: [
      ...nextSnapshot.transactions,
      {
        ...repayment,
        id: "tx-lent-plan",
        status: "scheduled",
        occurredAt: new Date(Date.now() + 86_400_000).toISOString(),
        recurrenceFrequency: "monthly",
      },
    ],
  };
  assert.equal(existingLoanEmi(planned, "acc-lent")?.id, "tx-lent-plan");

  const settled = applyRecordLoanRepayment(nextSnapshot, {
    loanAccountId: "acc-lent",
    sourceAccountId: "acc-bank",
    amountMinor: 30000,
  }).nextSnapshot;
  assert.equal(accountBalanceMap(settled).get("acc-lent").amountMinor, 0);
  assert.equal(isPastLoan(settled, settled.accounts[3]), true);
  const settledPlan = {
    ...settled,
    transactions: [...settled.transactions, planned.transactions.at(-1)],
  };
  assert.equal(existingLoanEmi(settledPlan, "acc-lent"), null);

  // Borrowed loans keep paying into the loan.
  const borrowed = applyRecordLoanRepayment(snapshot, {
    loanAccountId: "acc-loan",
    sourceAccountId: "acc-bank",
    amountMinor: 35000,
  });
  assert.equal(borrowed.repayment.type, "loan_repayment");
  assert.equal(
    accountBalanceMap(borrowed.nextSnapshot).get("acc-loan").amountMinor,
    -1200000 + 35000,
  );
});

test("LED-14: create_account accepts exactly the loanKind values its input schema advertises", async () => {
  const { MCP_TOOLS } = await import("../lib/src/mcp-server.js");
  const { applyCreateAccount } = await import("../lib/src/wallet-snapshot.js");
  const advertised = MCP_TOOLS.find((t) => t.name === "create_account").inputSchema.properties.loanKind.enum;
  const accepted = ["borrowed", "lent", "loan", "overdraft", "receivable"].filter((loanKind) => {
    try {
      applyCreateAccount(sampleSnapshot(), { name: `L ${loanKind}`, type: "loan", currency: "USD", openingBalanceMinor: 1000, loanKind });
      return true;
    } catch (error) {
      if (error instanceof WalletValidationError && error.code === "invalid_loan_kind") return false;
      throw error;
    }
  });
  assert.deepEqual(accepted, advertised);
  const lent = applyCreateAccount(sampleSnapshot(), { name: "To Sam", type: "loan", currency: "USD", openingBalanceMinor: 1000, loanKind: "lent" });
  assert.equal(lent.created.openingBalance.amountMinor, 1000);
  const borrowed = applyCreateAccount(sampleSnapshot(), { name: "Car", type: "overdraft", currency: "USD", openingBalanceMinor: 1000, loanKind: "borrowed" });
  assert.equal(borrowed.created.openingBalance.amountMinor, -1000);
});