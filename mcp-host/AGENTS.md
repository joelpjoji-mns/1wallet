# 1Wallet MCP Host — Agent & Operations Guide

This directory (`mcp-host/`) hosts the standalone and Vercel-deployed **Model Context Protocol (MCP)** server serving `https://onewallet-mcp.vercel.app`.

---

## Runtime & Deployment Invariants

1. **Node.js `>=24` Required (Do NOT pin to `22.x`)**
   - `mcp-host/package.json` must keep `"engines": { "node": ">=24" }`.
   - `firebase-admin@^14.7.0` and its `@firebase/*` dependencies require Node `>=24.12.0` (and `require(esm)` support).
   - `firebase-admin@^14.7.0` pulls `jwks-rsa@4.x` which calls `require('jose')` on pure-ESM `jose@6.x`. Even on Vercel `nodejs26.x`, Vercel's Rust bytecode loader (`/opt/rust/bytecode.js`) throws `ERR_REQUIRE_ESM` at module load!
   - Keep `"overrides": { "jwks-rsa": "3.2.2" }` in `mcp-host/package.json` so `jwks-rsa` resolves to CJS-safe `jose@4.15.9` while keeping `firebase-admin@^14.7.0` with **0 vulnerabilities**.
   - Pinning `"engines": { "node": "22.x" }` also overrides Vercel Project Settings (`26.x`) — keep `"engines": { "node": ">=24" }`.
   - `firebase/functions/package.json` is different: it must use a bare major, `"engines": { "node": "24" }`. firebase-tools turns `engines.node` into the runtime id `nodejs${engines.node}`, so `">=24"` fails deploy and the emulator with "not a supported version". `host.test.mjs` checks both files and the functions lockfile.
   - When debugging Vercel `FUNCTION_INVOCATION_FAILED` errors, always check the **Vercel Runtime Logs** and Node version first rather than downgrading `firebase-admin`.

2. **Post-Deploy Live Smoke Check**
   - After pushing changes that touch `mcp-host/`, verify the live endpoints once Vercel finishes deploying:
     - `GET https://onewallet-mcp.vercel.app/health` → **HTTP `200`** with `{"ok": true, ...}`
     - `GET https://onewallet-mcp.vercel.app/mcpTokens` (no token) → **HTTP `401`** (never `500`)

---

## Shared Core Parity Invariant

- `mcp-host/test/host.test.mjs` asserts that these files are **byte-for-byte identical** between `mcp-host/src/` and `firebase/functions/src/`:
  - `mcp-tokens.ts`
  - `wallet-snapshot.ts`
  - `mcp-server.ts`
  - `mcp-firestore.ts`
  - `deletion-job.ts`
- Always mirror edits to both directories and run `npm test` in both `mcp-host/` and `firebase/functions/`.

---

## Security & Validation Invariants

- **Bearer tokens**: 256-bit random secrets stored as SHA-256 hashes, verified in constant time.
- **Rate limiting**: Per-token sliding window (`120 req/min`, HTTP `429` + `Retry-After: 60`) in `src/handlers.ts`.
- **On-device secrets**: `encryptedDetails` are always redacted and preserved untouched by MCP reads/writes.
- **Validation**: `amountMinor` must be an integer; `categoryId` is mandatory for `expense` and `income`, optional for `adjustment`, and forbidden for `transfer` / `card_payment`; `counterAmountMinor` is only allowed on transfers; unknown fields are rejected.
- **Regression test invariant**: Every MCP or Vercel bug fix must add a BDD test in `mcp-host/test/host.test.mjs` and/or `firebase/functions/test/mcp.test.mjs` covering the entire bug class (e.g., all write tools reject read-only tokens; lockfile `jose` entries stay `<6`).
- **Env vars on Vercel**: `FIREBASE_SERVICE_ACCOUNT_JSON` and `APP_ORIGINS` (scoped to Production). Never print or commit secret values.

---

## Verification Checklist

```bash
cd mcp-host && npm test
cd ../firebase/functions && npm test
```
