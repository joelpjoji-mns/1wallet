# Mandatory Repo-Wide Regression Tests on Every Bug Fix

Whenever a user reports a bug or asks to fix something broken in **1Wallet**:

1. **Reproduce & root-cause**: Fix the underlying cause rather than suppressing symptoms or blindly downgrading dependencies.
2. **Audit the entire repo for the same bug class**: Search all matching code paths across Flutter (`lib/`), Companion PWA (`pwa/`), MCP host (`mcp-host/`), Firebase Functions (`firebase/functions/`), Firestore rules (`firebase/firestore.rules`), and CI workflows (`.github/workflows/`).
3. **Write a regression / BDD test covering the class of issue**:
   - Prefer a test that fails before the fix and passes after it.
   - Guard all matching components/endpoints/tools (not only the single reported screen or endpoint).
   - For Flutter UI bugs, check across 390 / 360 / 320 widths and AMOLED / Light themes.
   - For MCP/backend bugs, add BDD coverage in `mcp-host/test/host.test.mjs` and/or `firebase/functions/test/mcp.test.mjs`.
4. **Verify before pushing**: Run static analysis and the relevant test suites, and report each command with its exact result.
