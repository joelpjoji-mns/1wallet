import { test } from "node:test";
import assert from "node:assert/strict";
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
} from "../lib/mcp-tokens.js";
import {
  WalletSyncConflictError,
  accountBalanceMap,
  decodeChunkedSnapshot,
  decodeSnapshot,
  encodeChunkedSnapshot,
  formatMoney,
  hasWriteConflict,
  nextCloudRevision,
} from "../lib/wallet-snapshot.js";
import {
  handleJsonRpcMessage,
  handleRestApiRequest,
} from "../lib/mcp-server.js";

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
  const { MCP_TOOLS } = await import("../lib/mcp-server.js");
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
  assert.equal(pendingCaps.structuredContent.count, 1);
  assert.equal(pendingCaps.structuredContent.captureCandidates[0].id, "cap-1");
});
