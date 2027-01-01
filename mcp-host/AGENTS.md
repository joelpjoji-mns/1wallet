# 1Wallet MCP Host — Agent & Operations Guide

This directory (`mcp-host/`) hosts the standalone and Vercel-deployed **Model Context Protocol (MCP)** server serving `https://onewallet-mcp.vercel.app`.

It is the only server-side code. 1Wallet stays on the free Firebase Spark plan, so there are no Cloud Functions: `api/` on Vercel serves `mcp`, `mcpTokens`, `requestAccountDeletion`, `accountDeletionStatus` and the `purgeExpiredDeletionJobs` cron. The Flutter app and the PWA call only these Vercel URLs.

---

## Runtime & Deployment Invariants

1. **Node.js `>=24` Required (Do NOT pin to `22.x`)**
   - `mcp-host/package.json` must keep `"engines": { "node": ">=24" }`.
   - `firebase-admin@^14.7.0` and its `@firebase/*` dependencies require Node `>=24.12.0` (and `require(esm)` support).
   - `firebase-admin@^14.7.0` pulls `jwks-rsa@4.x` which calls `require('jose')` on pure-ESM `jose@6.x`. Even on Vercel `nodejs26.x`, Vercel's Rust bytecode loader (`/opt/rust/bytecode.js`) throws `ERR_REQUIRE_ESM` at module load!
   - Keep `"overrides": { "jwks-rsa": "3.2.2" }` in `mcp-host/package.json` so `jwks-rsa` resolves to CJS-safe `jose@4.15.9` while keeping `firebase-admin@^14.7.0` with **0 vulnerabilities**.
   - Pinning `"engines": { "node": "22.x" }` also overrides Vercel Project Settings (`26.x`) — keep `"engines": { "node": ">=24" }`.
   - When debugging Vercel `FUNCTION_INVOCATION_FAILED` errors, always check the **Vercel Runtime Logs** and Node version first rather than downgrading `firebase-admin`.

2. **Post-Deploy Live Smoke Check**
   - After pushing changes that touch `mcp-host/`, verify the live endpoints once Vercel finishes deploying:
     - `GET https://onewallet-mcp.vercel.app/health` → **HTTP `200`** with `{"ok": true, ...}`
     - `GET https://onewallet-mcp.vercel.app/mcpTokens` (no token) → **HTTP `401`** (never `500`)

---

## Tests

- `test/host.test.mjs`: Vercel handlers, CORS, rate limits, account deletion and packaging guards.
- `test/mcp.test.mjs` and the `*.suite.mjs` files it imports: tools, REST routes, ledger maths, privacy, pagination and write isolation against a synthetic rich wallet (`test/support/rich-wallet.mjs`).
- `test/deletion-job.test.mjs`: the account deletion protocol.
- `test/emulator.test.mjs` (`npm run test:emulator`): runs `lib/src/cli.js http` against the Auth and Firestore emulators. CI runs it inside `emulators:exec --only auth,firestore`.
- `knownIssue(...)` (`test/support/known-issue.mjs`) marks a reproduced bug that is not fixed yet; turn it into a normal test when you fix it.

---

## Security & Validation Invariants

- **Bearer tokens**: 256-bit random secrets stored as SHA-256 hashes, verified in constant time.
- **Rate limiting**: Per-token sliding window (`120 req/min`, HTTP `429` + `Retry-After: 60`) in `src/handlers.ts`. The limiter is in memory, so each Vercel serverless instance counts on its own: a client spread across cold starts or parallel instances can exceed the nominal limit, and a restart resets the counts. When the bucket map is full, only keys below their limit are evicted, so a blocked key stays blocked.
- **On-device secrets**: `encryptedDetails` are always redacted and preserved untouched by MCP reads/writes.
- **Validation**: `amountMinor` must be an integer; `categoryId` is mandatory for `expense` and `income`, optional for `adjustment`, and forbidden for `transfer` / `card_payment`; `counterAmountMinor` is only allowed on transfers and must equal `amountMinor` when both sides share a currency; currencies must be ones the app supports; dates must be real calendar dates (a date-only value is local midnight, like Flutter); unknown fields are rejected.
- **Privacy**: capture candidates never return the raw SMS/notification text (`hasRawText` only).
- **Forward compatibility**: unknown top-level keys, unknown per-record fields and records the codec cannot read are preserved through read-modify-write, and unreadable records are reported as `skippedRecords` instead of failing every tool.
- **Split records**: metadata edits preserve lines; changing an amount, account or category, or merging a split record, requires the app's split editor so lines cannot become inconsistent.
- **Regression test invariant**: Every MCP or Vercel bug fix must add a BDD test in `mcp-host/test/` (`host.test.mjs`, `mcp.test.mjs` or a `*.suite.mjs`) covering the entire bug class (e.g., all write tools reject read-only tokens; lockfile `jose` entries stay `<6`).
- **Env vars on Vercel**: `FIREBASE_SERVICE_ACCOUNT_JSON` and `APP_ORIGINS` (scoped to Production). Never print or commit secret values.

---

## Verification Checklist

```bash
cd mcp-host && npm ci && npm test
# Emulator tests (Java 21+), from the repository root:
npx firebase-tools@15.19.0 emulators:exec --only auth,firestore --project demo-1wallet-rules "npm --prefix mcp-host run test:emulator && npm --prefix firebase test"
```
