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
