import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import { Readable } from "node:stream";
import {
  applySecurityHeaders,
  enforceTokenRateLimitForTest,
  handleAccountDeletionStatusHttp,
  handleHealthRequest,
  handleMcpHttp,
  handleMcpTokensHttp,
  handleRequestAccountDeletionHttp,
  readJsonBody,
  resetRateLimitersForTest,
} from "../lib/src/handlers.js";
import {
  SlidingWindowRateLimiter,
  decodeSafePathId,
} from "../lib/src/mcp-tokens.js";
import {
  accountBalanceMap,
  cashCurrencyBalancesForAccount,
  computeNetWorth,
  decodeSnapshot,
  loanRepaidMinor,
  rateBetween,
  sourceDelta,
} from "../lib/src/wallet-snapshot.js";
import {
  buildWalletSummary,
  handleRestApiRequest,
} from "../lib/src/mcp-server.js";

function createMockRes() {
  const headers = {};
  let body = "";
  return {
    statusCode: 0,
    headers,
    getBody: () => body,
    setHeader(k, v) {
      headers[k.toLowerCase()] = v;
    },
    end(chunk = "") {
      body += chunk;
    },
  };
}

function assertSecurityHeaders(headers) {
  assert.equal(headers["cache-control"], "no-store");
  assert.equal(headers["x-content-type-options"], "nosniff");
  assert.equal(headers["x-frame-options"], "DENY");
  assert.equal(headers["referrer-policy"], "no-referrer");
}

test("shared MCP core modules match firebase/functions/src identically", () => {
  const shared = [
    "mcp-tokens.ts",
    "wallet-snapshot.ts",
    "mcp-server.ts",
    "mcp-firestore.ts",
    "deletion-job.ts",
  ];
  for (const name of shared) {
    const fnBuf = readFileSync(resolve("..", "firebase", "functions", "src", name));
    const hostBuf = readFileSync(resolve("src", name));
    assert.ok(
      hostBuf.equals(fnBuf),
      `${name} drifted from firebase/functions/src/${name}`,
    );
  }
});

test("health handler responds with 200 JSON, CORS headers, and security headers", async () => {
  const req = Readable.from([]);
  req.method = "GET";
  req.url = "/health";
  req.headers = {};
  const res = createMockRes();

  await handleHealthRequest(req, res);
  assert.equal(res.statusCode, 200);
  assert.equal(res.headers["access-control-allow-origin"], "*");
  assertSecurityHeaders(res.headers);
  const parsed = JSON.parse(res.getBody());
  assert.equal(parsed.ok, true);
  assert.equal(parsed.service, "1wallet-mcp-host");
});

test("mcpTokens CORS allowlist trims APP_ORIGINS, allows configured origins, and blocks arbitrary origins", async () => {
  const prevOrigins = process.env.APP_ORIGINS;
  process.env.APP_ORIGINS = "  https://wallet-1a5af.web.app , https://custom.example.com  ";
  try {
    for (const origin of ["https://wallet-1a5af.web.app", "https://custom.example.com"]) {
      const req = Readable.from([]);
      req.method = "OPTIONS";
      req.url = "/mcpTokens";
      req.headers = { origin };
      const res = createMockRes();
      await handleMcpTokensHttp(req, res);
      assert.equal(res.statusCode, 204);
      assert.equal(res.headers["access-control-allow-origin"], origin);
      assertSecurityHeaders(res.headers);
    }

    const deniedReq = Readable.from([]);
    deniedReq.method = "OPTIONS";
    deniedReq.url = "/mcpTokens";
    deniedReq.headers = { origin: "https://evil.example.com" };
    const deniedRes = createMockRes();
    await handleMcpTokensHttp(deniedReq, deniedRes);
    assert.equal(deniedRes.statusCode, 204);
    assert.equal(deniedRes.headers["access-control-allow-origin"], undefined);
    assertSecurityHeaders(deniedRes.headers);
  } finally {
    if (prevOrigins === undefined) delete process.env.APP_ORIGINS;
    else process.env.APP_ORIGINS = prevOrigins;
  }
});

test("vercel.json declares security headers for all routes", () => {
  const vercel = JSON.parse(readFileSync(resolve("vercel.json"), "utf8"));
  const headerRule = (vercel.headers ?? []).find((r) => r.source === "/(.*)");
  assert.ok(headerRule, "vercel.json must configure security headers on /(.*)");
  const map = Object.fromEntries(
    headerRule.headers.map((h) => [h.key.toLowerCase(), h.value]),
  );
  assertSecurityHeaders(map);
});

test("mcp endpoint rejects unauthenticated calls cleanly with security headers", async () => {
  resetRateLimitersForTest();
  const prev = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    const req = Readable.from([JSON.stringify({ jsonrpc: "2.0", id: 1, method: "ping" })]);
    req.method = "POST";
    req.url = "/mcp";
    req.headers = {};
    const res = createMockRes();
    await handleMcpHttp(req, res);
    assert.equal(res.statusCode, 401);
    assertSecurityHeaders(res.headers);
    assert.ok(String(res.headers["www-authenticate"] ?? "").includes("1wallet-mcp"));
    assert.equal(/[\r\n]/.test(String(res.headers["www-authenticate"] ?? "")), false);
    const json = JSON.parse(res.getBody());
    assert.equal(json.error.data.reason, "missing_token");
  } finally {
    if (prev === undefined) delete process.env.FIRESTORE_EMULATOR_HOST;
    else process.env.FIRESTORE_EMULATOR_HOST = prev;
  }
});

test("balance math matches Dart ledger_selectors for fee, interest, cashback, archived loans, multi-currency cash & FX", () => {
  const snapshot = decodeSnapshot({
    preferences: {
      baseCurrency: "INR",
      displayCurrency: "INR",
      enabledCurrencies: ["INR", "GBP", "USD", "EUR"],
      locale: "en_IN",
      startDayOfMonth: 1,
      hideSkippedInHistory: false,
    },
    exchangeRates: [
      {
        base: "GBP",
        quote: "INR",
        rate: 118.0,
        asOfDate: "2026-12-01T00:00:00.000Z",
        provider: "fawazahmed0",
      },
      {
        base: "GBP",
        quote: "INR",
        rate: 120.6195,
        asOfDate: "2026-12-10T19:34:34.803Z",
        provider: "fawazahmed0",
      },
      {
        base: "USD",
        quote: "INR",
        rate: 85.0,
        asOfDate: "2026-12-10T19:34:34.803Z",
        provider: "fawazahmed0",
      },
      {
        base: "INR",
        quote: "EUR",
        rate: 0.011,
        asOfDate: "2026-12-10T19:34:34.803Z",
        provider: "fawazahmed0",
      },
    ],
    accounts: [
      {
        id: "acc-bank",
        name: "ICICI Bank",
        type: "bank",
        currency: "INR",
        openingBalance: { amountMinor: 0, currency: "INR" },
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
        name: "ICICI Coral Credit Card",
        type: "credit_card",
        currency: "INR",
        openingBalance: { amountMinor: 0, currency: "INR" },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 1,
      },
      {
        id: "acc-cash",
        name: "Cash",
        type: "cash",
        currency: "INR",
        openingBalance: { amountMinor: 0, currency: "INR" },
        openingBalances: [
          { amountMinor: 1000, currency: "INR" },
          { amountMinor: 5000, currency: "GBP" },
        ],
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 2,
      },
      {
        id: "acc-loan-archived",
        name: "Anu Loan",
        type: "loan",
        currency: "INR",
        openingBalance: { amountMinor: -100000, currency: "INR" },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: false,
        isArchived: true,
        isDeleted: false,
        sortOrder: 3,
      },
      {
        id: "acc-archived-positive",
        name: "Old Archived Asset",
        type: "bank",
        currency: "INR",
        openingBalance: { amountMinor: 99900, currency: "INR" },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: false,
        isArchived: true,
        isDeleted: false,
        sortOrder: 4,
      },
    ],
    transactions: [
      {
        id: "t1",
        type: "income",
        status: "cleared",
        accountId: "acc-bank",
        amount: { amountMinor: 500000, currency: "INR" },
        occurredAt: "2026-12-01T10:00:00.000Z",
      },
      {
        id: "t2",
        type: "interest_in",
        status: "cleared",
        accountId: "acc-bank",
        amount: { amountMinor: 12000, currency: "INR" },
        occurredAt: "2026-12-02T10:00:00.000Z",
      },
      {
        id: "t3",
        type: "fee",
        status: "cleared",
        accountId: "acc-bank",
        amount: { amountMinor: 5000, currency: "INR" },
        occurredAt: "2026-12-03T10:00:00.000Z",
      },
      {
        id: "t4",
        type: "lent",
        status: "cleared",
        accountId: "acc-bank",
        amount: { amountMinor: 25000, currency: "INR" },
        occurredAt: "2026-12-04T10:00:00.000Z",
      },
      {
        id: "t5",
        type: "investment_buy",
        status: "cleared",
        accountId: "acc-bank",
        amount: { amountMinor: 100000, currency: "INR" },
        occurredAt: "2026-12-05T10:00:00.000Z",
      },
      {
        id: "t6",
        type: "investment_sell",
        status: "cleared",
        accountId: "acc-bank",
        amount: { amountMinor: 30000, currency: "INR" },
        occurredAt: "2026-12-06T10:00:00.000Z",
      },
      {
        id: "c1",
        type: "expense",
        status: "cleared",
        accountId: "acc-card",
        amount: { amountMinor: 100000, currency: "INR" },
        occurredAt: "2026-12-06T12:00:00.000Z",
      },
      {
        id: "c2",
        type: "fee",
        status: "cleared",
        accountId: "acc-card",
        amount: { amountMinor: 50000, currency: "INR" },
        occurredAt: "2026-12-07T12:00:00.000Z",
      },
      {
        id: "c3",
        type: "interest_out",
        status: "cleared",
        accountId: "acc-card",
        amount: { amountMinor: 200000, currency: "INR" },
        occurredAt: "2026-12-08T12:00:00.000Z",
      },
      {
        id: "c4",
        type: "cashback",
        status: "cleared",
        accountId: "acc-card",
        amount: { amountMinor: 10000, currency: "INR" },
        occurredAt: "2026-12-09T12:00:00.000Z",
      },
      {
        id: "c5",
        type: "card_payment",
        status: "cleared",
        accountId: "acc-bank",
        counterAccountId: "acc-card",
        amount: { amountMinor: 250000, currency: "INR" },
        counterAmount: { amountMinor: 250000, currency: "INR" },
        occurredAt: "2026-12-09T14:00:00.000Z",
      },
      {
        id: "l2",
        type: "fee",
        status: "cleared",
        accountId: "acc-loan-archived",
        amount: { amountMinor: 50000, currency: "INR" },
        occurredAt: "2026-11-02T10:00:00.000Z",
      },
      {
        id: "l3",
        type: "interest_out",
        status: "cleared",
        accountId: "acc-loan-archived",
        amount: { amountMinor: 50000, currency: "INR" },
        occurredAt: "2026-11-03T10:00:00.000Z",
      },
      {
        id: "l4",
        type: "loan_repayment",
        status: "cleared",
        accountId: "acc-bank",
        counterAccountId: "acc-loan-archived",
        amount: { amountMinor: 200000, currency: "INR" },
        counterAmount: { amountMinor: 200000, currency: "INR" },
        occurredAt: "2026-11-10T10:00:00.000Z",
      },
    ],
  });

  assert.equal(sourceDelta(snapshot.transactions[2]), -5000);
  const balances = accountBalanceMap(snapshot);
  assert.equal(balances.get("acc-bank")?.amountMinor, -38000);
  assert.equal(balances.get("acc-card")?.amountMinor, -90000);
  assert.equal(balances.get("acc-cash")?.amountMinor, 604098);
  assert.equal(balances.get("acc-loan-archived")?.amountMinor, 0);

  assert.equal(rateBetween(snapshot, "GBP", "INR"), 120.6195);
  assert.ok(Math.abs((rateBetween(snapshot, "USD", "EUR") ?? 0) - 85 * 0.011) < 1e-9);

  const nw = computeNetWorth(snapshot);
  assert.equal(nw.assets.amountMinor, 604098);
  assert.equal(nw.liabilities.amountMinor, -38000 - 90000);
  assert.equal(nw.total.amountMinor, 604098 - 128000);

  const summary = buildWalletSummary(
    {
      hasCloudBackup: true,
      snapshot,
      meta: { updatedAtToken: 1, lastWriterDeviceId: "a", cloudRevision: 10, chunkCount: 1 },
    },
    30,
    new Date("2026-12-11T00:00:00.000Z"),
  );
  assert.equal(summary.netWorth.totalMinor, nw.total.amountMinor);
  assert.ok(summary.recentFlow.expenseMinor > 100000);
});

test("BDD: Both mcp-host and firebase/functions enforce engines.node >=24, CJS-safe jose (<6), jwks-rsa@3.2.2, and valid main/start targets", () => {
  const packages = [
    { label: "mcp-host", dir: resolve(".") },
    { label: "firebase/functions", dir: resolve("..", "firebase", "functions") },
  ];
  for (const { label, dir } of packages) {
    const pkg = JSON.parse(readFileSync(join(dir, "package.json"), "utf8"));
    const engine = String(pkg?.engines?.node ?? "").trim();
    assert.ok(engine.length > 0, `${label}/package.json must declare engines.node >=24`);
    const match = engine.match(/(\d+)/);
    assert.ok(match, `${label} engines.node '${engine}' must specify a major Node version`);
    const major = Number(match[1]);
    assert.ok(major >= 24, `${label} engines.node '${engine}' must be >=24`);
    assert.ok(!/^22(\.|$|x)/i.test(engine), `${label} engines.node must not pin Node 22.x`);
    assert.equal(pkg.overrides?.["jwks-rsa"], "3.2.2", `${label} must pin jwks-rsa override to 3.2.2`);
    // lib/ is gitignored build output. mcp-host builds itself before its
    // tests, but firebase/functions may not be built yet when this runs
    // (CI runs this suite first), so accept the TypeScript source that
    // compiles to the main target: lib/index.js <- src/index.ts,
    // lib/src/cli.js <- src/cli.ts.
    const mainSource = pkg.main
      .replace(/^lib\//, "src/")
      .replace(/^src\/src\//, "src/")
      .replace(/\.js$/, ".ts");
    assert.ok(
      existsSync(join(dir, pkg.main)) || existsSync(join(dir, mainSource)),
      `${label}/package.json main target '${pkg.main}' (or its source '${mainSource}') must exist`,
    );

    const lock = JSON.parse(readFileSync(join(dir, "package-lock.json"), "utf8"));
    assert.equal(
      lock.version,
      pkg.version,
      `${label}/package-lock.json version must stay synced with package.json`,
    );
    const joseEntries = Object.entries(lock?.packages ?? {}).filter(
      ([key]) => key === "node_modules/jose" || key.endsWith("/node_modules/jose"),
    );
    assert.ok(joseEntries.length > 0, `${label}: jose must exist in package-lock.json`);
    for (const [pkgPath, meta] of joseEntries) {
      const version = String(meta?.version ?? "");
      const joseMajor = Number(version.split(".")[0]);
      assert.ok(
        Number.isFinite(joseMajor) && joseMajor < 6,
        `${label}: ${pkgPath}@${version} is pure ESM and breaks Vercel require(esm)`,
      );
    }
    const jwksEntries = Object.entries(lock?.packages ?? {}).filter(
      ([key]) => key === "node_modules/jwks-rsa" || key.endsWith("/node_modules/jwks-rsa"),
    );
    assert.ok(jwksEntries.length > 0, `${label}: jwks-rsa must exist in package-lock.json`);
    for (const [pkgPath, meta] of jwksEntries) {
      assert.equal(meta?.version, "3.2.2", `${label}: ${pkgPath} must resolve to 3.2.2`);
    }
  }

  // Verify mcp-host start:http and start:stdio targets exist.
  const hostPkg = JSON.parse(readFileSync(resolve("package.json"), "utf8"));
  for (const scriptName of ["start:http", "start:stdio"]) {
    const script = String(hostPkg.scripts?.[scriptName] ?? "");
    const m = /node\s+(\S+\.js)/.exec(script);
    assert.ok(m, `${scriptName} must invoke a compiled JS entrypoint`);
    assert.ok(existsSync(resolve(m[1])), `${scriptName} target '${m[1]}' must exist after build`);
  }
});

test("BDD: Given compiled Vercel API entrypoints, every handler module imports cleanly without ERR_REQUIRE_ESM", async () => {
  const healthMod = await import("../lib/api/health.js");
  const mcpMod = await import("../lib/api/mcp.js");
  const tokensMod = await import("../lib/api/mcpTokens.js");
  const reqDelMod = await import("../lib/api/requestAccountDeletion.js");
  const statusDelMod = await import("../lib/api/accountDeletionStatus.js");
  assert.equal(typeof healthMod.default, "function");
  assert.equal(typeof mcpMod.default, "function");
  assert.equal(typeof tokensMod.default, "function");
  assert.equal(typeof reqDelMod.default, "function");
  assert.equal(typeof statusDelMod.default, "function");
});

test("BDD: Given an unauthenticated ping to /mcpTokens, server returns 401 with security headers", async () => {
  resetRateLimitersForTest();
  const prev = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    const req = Readable.from([]);
    req.method = "GET";
    req.url = "/mcpTokens";
    req.headers = {};
    const res = createMockRes();
    await handleMcpTokensHttp(req, res);
    assert.equal(res.statusCode, 401);
    assertSecurityHeaders(res.headers);
    const json = JSON.parse(res.getBody());
    assert.equal(json.error, "authentication_required");
  } finally {
    if (prev === undefined) delete process.env.FIRESTORE_EMULATOR_HOST;
    else process.env.FIRESTORE_EMULATOR_HOST = prev;
  }
});

test("BDD: GET /v1/accounts/match is not shadowed by /v1/accounts/:id", async () => {
  const snapshot = decodeSnapshot({
    preferences: { baseCurrency: "INR", displayCurrency: "INR" },
    accounts: [
      {
        id: "acc-hdfc",
        name: "HDFC Salary",
        type: "bank",
        currency: "INR",
        accountLast4: "4321",
        openingBalance: { amountMinor: 100000, currency: "INR" },
      },
    ],
  });
  const gateway = {
    async readWallet() {
      return {
        hasCloudBackup: true,
        snapshot,
        meta: { updatedAtToken: 1, lastWriterDeviceId: "app", cloudRevision: 1, chunkCount: 1 },
      };
    },
    async mutateWallet() {
      throw new Error("unexpected write");
    },
  };
  const res = await handleRestApiRequest(
    { method: "GET", path: "/v1/accounts/match", query: { last4: "XX4321" }, body: undefined },
    gateway,
    {
      token: {
        id: "tok",
        uid: "u1",
        name: "R",
        tokenHash: "a".repeat(64),
        tokenPrefix: "1w_mcp_...",
        scope: "read",
        createdAtMs: 0,
        expiresAtMs: null,
        revokedAtMs: null,
        lastUsedAtMs: null,
        usageCount: 0,
      },
    },
  );
  assert.equal(res.status, 200);
  assert.equal(res.body.matched, true);
  assert.equal(res.body.matches[0].id, "acc-hdfc");
});

test("BDD: rate limiter enforces sliding window, charges batch cost, bounds buckets, and triggers HTTP 429 + Retry-After", async () => {
  const limiter = new SlidingWindowRateLimiter({
    windowMs: 60_000,
    maxRequests: 10,
    maxBuckets: 3,
  });
  const now = 1_700_000_000_000;
  limiter.consume("t1", 6, now);
  limiter.consume("t1", 4, now + 10);
  assert.throws(
    () => limiter.consume("t1", 1, now + 20),
    (err) => err.statusCode === 429 && err.code === "rate_limited",
  );
  // Batch cost larger than remaining quota is rejected atomically.
  limiter.consume("t2", 7, now);
  assert.throws(
    () => limiter.consume("t2", 4, now + 5),
    (err) => err.statusCode === 429,
  );
  limiter.consume("t2", 3, now + 6);

  // Bounded bucket eviction.
  limiter.consume("t3", 1, now);
  limiter.consume("t4", 1, now + 1);
  assert.ok(limiter.bucketCount <= 3);

  // Per-token helper enforces 120 req/min limit.
  resetRateLimitersForTest();
  for (let i = 0; i < 4; i++) {
    enforceTokenRateLimitForTest("tok-batch", 25, now);
  }
  enforceTokenRateLimitForTest("tok-batch", 20, now);
  assert.throws(
    () => enforceTokenRateLimitForTest("tok-batch", 1, now),
    (err) => err.statusCode === 429,
  );

  // Pre-auth per-IP HTTP 429 with Retry-After: 60 on /mcp and /mcpTokens.
  resetRateLimitersForTest();
  const prev = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    for (let i = 0; i < 240; i++) {
      const req = Readable.from([]);
      req.method = "POST";
      req.url = "/mcp";
      req.headers = { "x-forwarded-for": "203.0.113.10" };
      const res = createMockRes();
      await handleMcpHttp(req, res);
      assert.equal(res.statusCode, 401);
    }
    const blockedReq = Readable.from([]);
    blockedReq.method = "POST";
    blockedReq.url = "/mcp";
    blockedReq.headers = { "x-forwarded-for": "203.0.113.10" };
    const blockedRes = createMockRes();
    await handleMcpHttp(blockedReq, blockedRes);
    assert.equal(blockedRes.statusCode, 429);
    assert.equal(blockedRes.headers["retry-after"], "60");
    assertSecurityHeaders(blockedRes.headers);

    for (let i = 0; i < 240; i++) {
      const req = Readable.from([]);
      req.method = "GET";
      req.url = "/mcpTokens";
      req.headers = { "x-forwarded-for": "203.0.113.20" };
      const res = createMockRes();
      await handleMcpTokensHttp(req, res);
      assert.equal(res.statusCode, 401);
    }
    const blockedTokReq = Readable.from([]);
    blockedTokReq.method = "GET";
    blockedTokReq.url = "/mcpTokens";
    blockedTokReq.headers = { "x-forwarded-for": "203.0.113.20" };
    const blockedTokRes = createMockRes();
    await handleMcpTokensHttp(blockedTokReq, blockedTokRes);
    assert.equal(blockedTokRes.statusCode, 429);
    assert.equal(blockedTokRes.headers["retry-after"], "60");
    assertSecurityHeaders(blockedTokRes.headers);
  } finally {
    resetRateLimitersForTest();
    if (prev === undefined) delete process.env.FIRESTORE_EMULATOR_HOST;
    else process.env.FIRESTORE_EMULATOR_HOST = prev;
  }
});

test("BDD: readJsonBody handles Buffer byteLength accurately and decodeSafePathId rejects malformed/traversal IDs", async () => {
  const valid = await readJsonBody({ body: Buffer.from('{"ok":true}', "utf8") }, 32);
  assert.deepEqual(valid, { ok: true });

  await assert.rejects(
    readJsonBody({ body: Buffer.from('{"big":"1234567890"}', "utf8") }, 10),
    (err) => err.statusCode === 413 && err.code === "payload_too_large",
  );
  await assert.rejects(
    readJsonBody({ body: Buffer.from("{bad-json", "utf8") }, 32),
    SyntaxError,
  );
  assert.equal(await readJsonBody({ body: Buffer.from("   ", "utf8") }, 32), undefined);

  assert.equal(decodeSafePathId("abc-123"), "abc-123");
  for (const bad of ["%ZZ", "a%2Fb", "a%5Cb", "..%2Fx", "..", "a%00b"]) {
    assert.throws(
      () => decodeSafePathId(bad, "tokenId"),
      (err) => err.statusCode === 400 && err.code === "invalid_path_param",
      `Expected 400 for ${bad}`,
    );
  }
});

test("BDD: POST /mcpTokens returns 400 on malformed JSON and invalid path params instead of 500", async () => {
  // Run the mock Auth emulator server inside the same child process (with its own fresh Firebase app).
  const script = `
    import assert from "node:assert/strict";
    import { createServer } from "node:http";
    import { Readable } from "node:stream";

    const mockAuth = createServer((req, res) => {
      res.setHeader("Content-Type", "application/json");
      if ((req.url ?? "").includes("accounts:lookup")) {
        res.end(JSON.stringify({ users: [{ localId: "u-test-1", validSince: "0" }] }));
        return;
      }
      res.statusCode = 404;
      res.end("{}");
    });
    await new Promise((resolveListen) => mockAuth.listen(0, "127.0.0.1", resolveListen));
    const addr = mockAuth.address();
    process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:" + addr.port;
    process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
    process.env.FIREBASE_PROJECT_ID = "demo-1wallet-rules";

    const { handleMcpTokensHttp } = await import("./lib/src/handlers.js");
    const header = Buffer.from(JSON.stringify({ alg: "none", typ: "JWT" })).toString("base64url");
    const nowSec = Math.floor(Date.now() / 1000);
    const payload = Buffer.from(JSON.stringify({
      iss: "https://securetoken.google.com/demo-1wallet-rules",
      aud: "demo-1wallet-rules",
      sub: "u-test-1",
      user_id: "u-test-1",
      auth_time: nowSec,
      iat: nowSec,
      exp: nowSec + 3600,
    })).toString("base64url");
    const fakeJwt = header + "." + payload + ".";

    const run = async (method, url, body) => {
      const req = Readable.from(body === undefined ? [] : [body]);
      req.method = method;
      req.url = url;
      req.headers = { authorization: "Bearer " + fakeJwt };
      let out = "";
      const headers = {};
      const res = {
        statusCode: 0,
        setHeader(k, v) { headers[k.toLowerCase()] = v; },
        end(c = "") { out += c; },
      };
      await handleMcpTokensHttp(req, res);
      return { status: res.statusCode, headers, body: out ? JSON.parse(out) : null };
    };

    try {
      const badJson = await run("POST", "/mcpTokens", "{not-json");
      assert.equal(badJson.status, 400);
      assert.equal(badJson.body.error, "invalid_json");
      assert.equal(badJson.headers["cache-control"], "no-store");

      const badEncoding = await run("POST", "/mcpTokens/%ZZ/revoke");
      assert.equal(badEncoding.status, 400);
      assert.equal(badEncoding.body.error, "invalid_path_param");

      const traversal = await run("DELETE", "/mcpTokens/..%2Fsecret");
      assert.equal(traversal.status, 400);
      assert.equal(traversal.body.error, "invalid_path_param");
    } finally {
      mockAuth.closeAllConnections?.();
      await new Promise((resolveClose) => mockAuth.close(resolveClose));
    }
  `;
  const child = spawnSync(process.execPath, ["--input-type=module", "-e", script], {
    cwd: resolve("."),
    env: { PATH: process.env.PATH },
    encoding: "utf8",
    timeout: 15_000,
  });
  assert.equal(child.status, 0, `Subprocess failed:\n${child.stdout}\n${child.stderr}`);
});

test("BDD: firebase/functions/src/index.ts trims APP_ORIGINS, falls back cleanly, uses optional rawBody, sequential batches, and rate limiters", () => {
  const indexSrc = readFileSync(resolve("..", "firebase", "functions", "src", "index.ts"), "utf8");
  assert.ok(indexSrc.includes(".map((o) => o.trim())"), "APP_ORIGINS entries must be trimmed");
  assert.ok(indexSrc.includes("DEFAULT_ALLOWED_ORIGINS"), "APP_ORIGINS must fall back to defaults");
  assert.ok(!/request\.rawBody\.length/.test(indexSrc), "must use optional chaining request.rawBody?.length ?? 0");
  assert.ok(indexSrc.includes("extractBearerToken(request.headers.authorization)"), "requestAccountDeletion must use case-insensitive extractBearerToken");
  assert.ok(indexSrc.includes("SlidingWindowRateLimiter"), "firebase/functions must apply rate limiters");
  assert.ok(indexSrc.includes("ipRateLimiter.consume"), "firebase/functions must apply pre-auth IP rate limiting");
  assert.ok(indexSrc.includes("tokenRateLimiter.consume(tokenRecord.id, payload.length - 1)"), "batch requests must be charged by batch.length");
  assert.ok(!/Promise\.all\(\s*payload\.map/.test(indexSrc), "JSON-RPC batches must execute sequentially");
  assert.ok(indexSrc.includes("decodeSafePathId"), "firebase/functions must safely decode path IDs");
  assert.ok(indexSrc.includes("applySecurityHeaders"), "firebase/functions must set security headers");
  assert.ok(indexSrc.includes("Retry-After"), "firebase/functions must set Retry-After on 429");

  const handlersSrc = readFileSync(resolve("src", "handlers.ts"), "utf8");
  assert.ok(!/Promise\.all\(\s*payload\.map/.test(handlersSrc), "handlers.ts batches must execute sequentially");
  assert.ok(!/error instanceof Error \? error\.message/.test(handlersSrc), "handlers.ts must not log raw error.message");
  assert.ok(handlersSrc.includes("tokenRateLimiter.consume(tokenRecord.id, payload.length - 1)"));

  const cliSrc = readFileSync(resolve("src", "cli.ts"), "utf8");
  assert.ok(cliSrc.includes('host === "0.0.0.0" || host === "::" ? "false" : "true"'));
  assert.ok(cliSrc.includes("MAX_STDIO_LINE_BYTES"));
  assert.ok(cliSrc.includes("port > 65535"));
  assert.equal(typeof applySecurityHeaders, "function");
});

test("BDD: firebase-app validates GOOGLE_APPLICATION_CREDENTIALS JSON safely", () => {
  const dir = mkdtempSync(join(tmpdir(), "1w-creds-"));
  const badPath = join(dir, "bad.json");
  const incompletePath = join(dir, "incomplete.json");
  writeFileSync(badPath, "{not-valid-json");
  writeFileSync(incompletePath, JSON.stringify({ project_id: "p1", client_email: "" }));
  try {
    for (const file of [badPath, incompletePath]) {
      const child = spawnSync(
        process.execPath,
        [
          "--input-type=module",
          "-e",
          `import { getFirebaseAdmin } from "./lib/src/firebase-app.js"; getFirebaseAdmin();`,
        ],
        {
          cwd: resolve("."),
          env: {
            PATH: process.env.PATH,
            GOOGLE_APPLICATION_CREDENTIALS: file,
          },
          encoding: "utf8",
        },
      );
      assert.notEqual(child.status, 0);
      assert.ok(
        child.stderr.includes("GOOGLE_APPLICATION_CREDENTIALS"),
        `Expected clean credentials error, got: ${child.stderr}`,
      );
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("BDD: firebase/functions/src/index.ts sanitizes query keys, rejects array body on mcpTokens POST, and guards stage('failed')", () => {
  const fnIndex = readFileSync(
    resolve("../firebase/functions/src/index.ts"),
    "utf8",
  );
  assert.ok(fnIndex.includes("DANGEROUS_QUERY_KEYS"));
  assert.ok(fnIndex.includes('"__proto__"'));
  assert.ok(fnIndex.includes('"constructor"'));
  assert.ok(fnIndex.includes('"prototype"'));
  assert.ok(fnIndex.includes('"__path"'));
  assert.ok(fnIndex.includes("!Array.isArray(request.body)"));
  assert.match(fnIndex, /try\s*\{\s*await stage\("failed"\);\s*\}\s*catch/);
});

test("BDD: Spark-compatible account deletion endpoints enforce method, CORS, auth, receipt validation, size limits, rate limits, and vercel rewrites", async () => {
  resetRateLimitersForTest();
  const vercel = JSON.parse(readFileSync(resolve("vercel.json"), "utf8"));
  const rewrites = new Map((vercel.rewrites ?? []).map((r) => [r.source, r.destination]));
  assert.equal(rewrites.get("/requestAccountDeletion"), "/api/requestAccountDeletion");
  assert.equal(rewrites.get("/accountDeletionStatus"), "/api/accountDeletionStatus");

  const prevOrigins = process.env.APP_ORIGINS;
  const prevEmu = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.APP_ORIGINS = "https://wallet-1a5af.web.app";
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    // OPTIONS preflight
    for (const [handler, url] of [
      [handleRequestAccountDeletionHttp, "/requestAccountDeletion"],
      [handleAccountDeletionStatusHttp, "/accountDeletionStatus"],
    ]) {
      const optReq = Readable.from([]);
      optReq.method = "OPTIONS";
      optReq.url = url;
      optReq.headers = { origin: "https://wallet-1a5af.web.app" };
      const optRes = createMockRes();
      await handler(optReq, optRes);
      assert.equal(optRes.statusCode, 204);
      assert.equal(optRes.headers["access-control-allow-origin"], "https://wallet-1a5af.web.app");
      assertSecurityHeaders(optRes.headers);

      // GET rejected with 405
      const getReq = Readable.from([]);
      getReq.method = "GET";
      getReq.url = url;
      getReq.headers = {};
      const getRes = createMockRes();
      await handler(getReq, getRes);
      assert.equal(getRes.statusCode, 405);
      assert.equal(getRes.headers["allow"], "POST, OPTIONS");
      assertSecurityHeaders(getRes.headers);

      // Oversized body rejected with 413
      const bigReq = Readable.from([JSON.stringify({ receipt: "a".repeat(5000) })]);
      bigReq.method = "POST";
      bigReq.url = url;
      bigReq.headers = {};
      const bigRes = createMockRes();
      await handler(bigReq, bigRes);
      assert.equal(bigRes.statusCode, 413);
      assertSecurityHeaders(bigRes.headers);
    }

    // Missing Bearer token rejected cleanly with 401
    const unauthReq = Readable.from([JSON.stringify({ receipt: "a".repeat(43) })]);
    unauthReq.method = "POST";
    unauthReq.url = "/requestAccountDeletion";
    unauthReq.headers = { "x-forwarded-for": "198.51.100.1" };
    const unauthRes = createMockRes();
    await handleRequestAccountDeletionHttp(unauthReq, unauthRes);
    assert.equal(unauthRes.statusCode, 401);
    assert.equal(JSON.parse(unauthRes.getBody()).error, "authentication-required");
    assertSecurityHeaders(unauthRes.headers);

    // Invalid JSON rejected with 400
    const badJsonReq = Readable.from(["{not-json"]);
    badJsonReq.method = "POST";
    badJsonReq.url = "/requestAccountDeletion";
    badJsonReq.headers = { "x-forwarded-for": "198.51.100.2" };
    const badJsonRes = createMockRes();
    await handleRequestAccountDeletionHttp(badJsonReq, badJsonRes);
    assert.equal(badJsonRes.statusCode, 400);
    assert.equal(JSON.parse(badJsonRes.getBody()).error, "invalid_json");

    // Invalid receipt rejected with 400 on status endpoint
    const badReceiptReq = Readable.from([JSON.stringify({ receipt: "short" })]);
    badReceiptReq.method = "POST";
    badReceiptReq.url = "/accountDeletionStatus";
    badReceiptReq.headers = { "x-forwarded-for": "198.51.100.3" };
    const badReceiptRes = createMockRes();
    await handleAccountDeletionStatusHttp(badReceiptReq, badReceiptRes);
    assert.equal(badReceiptRes.statusCode, 400);
    assert.equal(JSON.parse(badReceiptRes.getBody()).error, "status-unavailable");
    assertSecurityHeaders(badReceiptRes.headers);

    // Rate limit enforces 20 req/min with 429 + Retry-After: 60
    resetRateLimitersForTest();
    for (let i = 0; i < 20; i++) {
      const req = Readable.from([JSON.stringify({ receipt: "a".repeat(43) })]);
      req.method = "POST";
      req.url = "/requestAccountDeletion";
      req.headers = { "x-forwarded-for": "198.51.100.44" };
      const res = createMockRes();
      await handleRequestAccountDeletionHttp(req, res);
      assert.equal(res.statusCode, 401);
    }
    const limitedReq = Readable.from([JSON.stringify({ receipt: "a".repeat(43) })]);
    limitedReq.method = "POST";
    limitedReq.url = "/requestAccountDeletion";
    limitedReq.headers = { "x-forwarded-for": "198.51.100.44" };
    const limitedRes = createMockRes();
    await handleRequestAccountDeletionHttp(limitedReq, limitedRes);
    assert.equal(limitedRes.statusCode, 429);
    assert.equal(limitedRes.headers["retry-after"], "60");
    assert.equal(JSON.parse(limitedRes.getBody()).error, "rate_limit_exceeded");
    assertSecurityHeaders(limitedRes.headers);
  } finally {
    resetRateLimitersForTest();
    if (prevOrigins === undefined) delete process.env.APP_ORIGINS;
    else process.env.APP_ORIGINS = prevOrigins;
    if (prevEmu === undefined) delete process.env.FIRESTORE_EMULATOR_HOST;
    else process.env.FIRESTORE_EMULATOR_HOST = prevEmu;
  }
});

test("F-11: wallet-snapshot respects currency boundaries, negative income sign, and cash counter legs", () => {
  const snapshot = decodeSnapshot({
    preferences: { baseCurrency: "USD", displayCurrency: "USD" },
    accounts: [
      { id: "usd", name: "USD Bank", type: "bank", currency: "USD", openingBalance: { amountMinor: 1000, currency: "USD" } },
      {
        id: "cash",
        name: "Cash",
        type: "cash",
        currency: "USD",
        openingBalance: { amountMinor: 1000, currency: "USD" },
        openingBalances: [{ amountMinor: 1000, currency: "USD" }],
      },
      { id: "loan", name: "Loan", type: "loan", currency: "USD", openingBalance: { amountMinor: -5000, currency: "USD" } },
    ],
    transactions: [
      {
        id: "fx-mismatch",
        type: "expense",
        status: "cleared",
        accountId: "usd",
        amount: { amountMinor: 500, currency: "EUR" },
        baseAmount: { amountMinor: 500, currency: "EUR" },
        occurredAt: "2026-01-02T00:00:00.000Z",
      },
      {
        id: "neg-income",
        type: "income",
        status: "cleared",
        accountId: "cash",
        amount: { amountMinor: -200, currency: "USD" },
        baseAmount: { amountMinor: -200, currency: "USD" },
        occurredAt: "2026-01-03T00:00:00.000Z",
      },
      {
        id: "cash-repay",
        type: "loan_repayment",
        status: "cleared",
        accountId: "usd",
        counterAccountId: "cash",
        amount: { amountMinor: 300, currency: "USD" },
        baseAmount: { amountMinor: 300, currency: "USD" },
        counterAmount: { amountMinor: 300, currency: "USD" },
        occurredAt: "2026-01-04T00:00:00.000Z",
      },
      {
        id: "loan-bad-fx",
        type: "loan_repayment",
        status: "cleared",
        accountId: "usd",
        counterAccountId: "loan",
        amount: { amountMinor: 100, currency: "EUR" },
        baseAmount: { amountMinor: 100, currency: "EUR" },
        counterAmount: { amountMinor: 100, currency: "EUR" },
        occurredAt: "2026-01-05T00:00:00.000Z",
      },
    ],
  });

  const balances = accountBalanceMap(snapshot);
  assert.equal(balances.get("usd")?.amountMinor, 700);
  const cashPockets = cashCurrencyBalancesForAccount(snapshot, snapshot.accounts[1]);
  assert.equal(cashPockets.find((m) => m.currency === "USD")?.amountMinor, 1100);
  assert.equal(loanRepaidMinor(snapshot, snapshot.accounts[2]), 0);
});

test("handlers.ts releases deletion job lease only inside a lease-checked transaction", () => {
  const handlersSrc = readFileSync(new URL("../src/handlers.ts", import.meta.url), "utf8");
  const releases = handlersSrc.match(/leaseUntil:\s*Timestamp\.fromMillis\(0\)/g) ?? [];
  assert.equal(releases.length, 2, "expected success-path and failure-path lease releases");
  assert.match(
    handlersSrc,
    /runTransaction\(async \(transaction\) => \{[\s\S]*?if \(snap\.get\("lease"\) === lease\) \{[\s\S]*?leaseUntil:\s*Timestamp\.fromMillis\(0\)/,
  );
  assert.match(
    handlersSrc,
    /runTransaction\(async \(transaction\) => \{[\s\S]*?if \(snap\.get\("lease"\) === ownedLease\) \{[\s\S]*?leaseUntil:\s*Timestamp\.fromMillis\(0\)/,
  );
});
