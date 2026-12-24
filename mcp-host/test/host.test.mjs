import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { Readable } from "node:stream";
import {
  handleHealthRequest,
  handleMcpHttp,
  handleMcpTokensHttp,
} from "../lib/src/handlers.js";
import {
  accountBalanceMap,
  computeNetWorth,
  decodeSnapshot,
  rateBetween,
  sourceDelta,
} from "../lib/src/wallet-snapshot.js";
import { buildWalletSummary } from "../lib/src/mcp-server.js";

test("shared MCP core modules match firebase/functions/src identically", () => {
  const shared = [
    "mcp-tokens.ts",
    "wallet-snapshot.ts",
    "mcp-server.ts",
    "mcp-firestore.ts",
  ];
  for (const name of shared) {
    const fnSrc = readFileSync(resolve("..", "firebase", "functions", "src", name), "utf8");
    const hostSrc = readFileSync(resolve("src", name), "utf8");
    assert.equal(hostSrc, fnSrc, `${name} drifted from firebase/functions/src/${name}`);
  }
});

test("health handler responds with 200 JSON and CORS headers", async () => {
  const req = Readable.from([]) ;
  req.method = "GET";
  req.url = "/health";
  req.headers = {};

  const headers = {};
  let body = "";
  const res = {
    statusCode: 0,
    setHeader(k, v) {
      headers[k.toLowerCase()] = v;
    },
    end(chunk = "") {
      body += chunk;
    },
  };

  await handleHealthRequest(req, res);
  assert.equal(res.statusCode, 200);
  assert.equal(headers["access-control-allow-origin"], "*");
  const parsed = JSON.parse(body);
  assert.equal(parsed.ok, true);
  assert.equal(parsed.service, "1wallet-mcp-host");
});

test("mcpTokens CORS allowlist allows Firebase Hosting origin and blocks arbitrary origins on preflight", async () => {
  const mkRes = () => {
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
  };

  const allowedReq = Readable.from([]);
  allowedReq.method = "OPTIONS";
  allowedReq.url = "/mcpTokens";
  allowedReq.headers = { origin: "https://wallet-1a5af.web.app" };
  const allowedRes = mkRes();
  await handleMcpTokensHttp(allowedReq, allowedRes);
  assert.equal(allowedRes.statusCode, 204);
  assert.equal(allowedRes.headers["access-control-allow-origin"], "https://wallet-1a5af.web.app");

  const deniedReq = Readable.from([]);
  deniedReq.method = "OPTIONS";
  deniedReq.url = "/mcpTokens";
  deniedReq.headers = { origin: "https://evil.example.com" };
  const deniedRes = mkRes();
  await handleMcpTokensHttp(deniedReq, deniedRes);
  assert.equal(deniedRes.statusCode, 204);
  assert.equal(deniedRes.headers["access-control-allow-origin"], undefined);
});

test("mcp endpoint rejects unauthenticated calls cleanly when Firebase creds configured via emulator env", async () => {
  const prev = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    const req = Readable.from([JSON.stringify({ jsonrpc: "2.0", id: 1, method: "ping" })]);
    req.method = "POST";
    req.url = "/mcp";
    req.headers = {};
    const headers = {};
    let body = "";
    const res = {
      statusCode: 0,
      setHeader(k, v) {
        headers[k.toLowerCase()] = v;
      },
      end(chunk = "") {
        body += chunk;
      },
    };
    await handleMcpHttp(req, res);
    assert.equal(res.statusCode, 401);
    assert.ok(String(headers["www-authenticate"] ?? "").includes("1wallet-mcp"));
    const json = JSON.parse(body);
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
      // Income & expense variants on Bank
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
      // Credit card: expense, fee, interest_out, cashback, card_payment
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
      // Archived loan with -100000 opening -50000 fee -50000 interest_out +200000 loan_repayment = 0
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

  // 1. Verified sourceDelta signs
  assert.equal(sourceDelta(snapshot.transactions[2]), -5000); // fee

  // 2. Account balances match hand-computed Dart math:
  // ICICI Bank = +500000 +12000 -5000 -25000 -100000 +30000 -250000(c5) -200000(l4) = -38000
  // ICICI Coral = -100000 -50000 -200000 +10000 +250000 = -90000
  // Cash = INR 1000 + GBP 5000 * 120.6195 = 1000 + 603098 = 604098 (₹6,040.98)
  // Archived loan = +100000 -50000 -50000 = 0... wait: loan opening/borrowed: if paid back cleanly
  const balances = accountBalanceMap(snapshot);
  assert.equal(balances.get("acc-bank")?.amountMinor, -38000);
  assert.equal(balances.get("acc-card")?.amountMinor, -90000);
  assert.equal(balances.get("acc-cash")?.amountMinor, 604098);
  assert.equal(balances.get("acc-loan-archived")?.amountMinor, 0);

  // 3. Exchange rate latest selection & baseCurrency multi-hop fallback (USD -> INR -> EUR)
  assert.equal(rateBetween(snapshot, "GBP", "INR"), 120.6195);
  assert.ok(Math.abs((rateBetween(snapshot, "USD", "EUR") ?? 0) - 85 * 0.011) < 1e-9);

  // 4. Net worth skips archived accounts (`acc-loan-archived`, `acc-archived-positive`) and reconciles cleanly
  const nw = computeNetWorth(snapshot);
  assert.equal(nw.assets.amountMinor, 604098);
  assert.equal(nw.liabilities.amountMinor, -38000 - 90000);
  assert.equal(nw.total.amountMinor, 604098 - 128000);

  // 5. buildWalletSummary net worth matches computeNetWorth & recentFlow includes interest_in/fee/cashback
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
  assert.ok(summary.recentFlow.expenseMinor > 100000); // includes fee + interest_out + lent + investment_buy + l4
});

test("BDD: Given Vercel runtime constraints, package.json engines.node requires >=24 to avoid ERR_REQUIRE_ESM", () => {
  const pkg = JSON.parse(readFileSync(resolve("package.json"), "utf8"));
  const engine = String(pkg?.engines?.node ?? "").trim();
  assert.ok(
    engine.length > 0,
    "mcp-host/package.json must declare engines.node >=24 so Vercel does not downgrade below Node 24",
  );
  const match = engine.match(/(\d+)/);
  assert.ok(match, `engines.node '${engine}' must specify a major Node version`);
  const major = Number(match[1]);
  assert.ok(
    major >= 24,
    `engines.node '${engine}' is below Node 24 — firebase-admin@14 + jwks-rsa/jose will crash on Vercel with ERR_REQUIRE_ESM`,
  );
  assert.ok(
    !/^22(\.|$|x)/i.test(engine),
    `engines.node '${engine}' pins Vercel to Node 22.x which triggers ERR_REQUIRE_ESM`,
  );
});

test("BDD: Given Vercel bytecode loader lacks require(esm), jwks-rsa must resolve to a CJS-safe jose (<6)", () => {
  const lock = JSON.parse(readFileSync(resolve("package-lock.json"), "utf8"));
  const joseEntries = Object.entries(lock?.packages ?? {}).filter(
    ([key]) => key === "node_modules/jose" || key.endsWith("/node_modules/jose"),
  );
  assert.ok(joseEntries.length > 0, "jose must exist in package-lock.json");
  for (const [pkgPath, meta] of joseEntries) {
    const version = String(meta?.version ?? "");
    const joseMajor = Number(version.split(".")[0]);
    assert.ok(
      Number.isFinite(joseMajor) && joseMajor < 6,
      `${pkgPath}@${version} is pure ESM and crashes Vercel /opt/rust/bytecode.js with ERR_REQUIRE_ESM when required by jwks-rsa`,
    );
  }
});

test("BDD: Given compiled Vercel API entrypoints, every handler module imports cleanly without ERR_REQUIRE_ESM", async () => {
  const healthMod = await import("../lib/api/health.js");
  const mcpMod = await import("../lib/api/mcp.js");
  const tokensMod = await import("../lib/api/mcpTokens.js");
  assert.equal(typeof healthMod.default, "function");
  assert.equal(typeof mcpMod.default, "function");
  assert.equal(typeof tokensMod.default, "function");
});

test("BDD: Given an unauthenticated ping to /mcpTokens, server returns 401 instead of crashing with 500", async () => {
  const prev = process.env.FIRESTORE_EMULATOR_HOST;
  process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
  try {
    const req = Readable.from([]);
    req.method = "GET";
    req.url = "/mcpTokens";
    req.headers = {};
    const headers = {};
    let body = "";
    const res = {
      statusCode: 0,
      setHeader(k, v) {
        headers[k.toLowerCase()] = v;
      },
      end(chunk = "") {
        body += chunk;
      },
    };
    await handleMcpTokensHttp(req, res);
    assert.equal(res.statusCode, 401);
    const json = JSON.parse(body);
    assert.equal(json.error, "authentication_required");
  } finally {
    if (prev === undefined) delete process.env.FIRESTORE_EMULATOR_HOST;
    else process.env.FIRESTORE_EMULATOR_HOST = prev;
  }
});
