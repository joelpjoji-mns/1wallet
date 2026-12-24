# 1Wallet — GitHub Copilot Instructions

Follow [AGENTS.md](../AGENTS.md) as the master repository guide.

## Mandatory Rules

1. **Bug Fix = Repo-Wide Audit + Automated Regression Test**:
   - Whenever the user reports a bug or you fix broken behavior:
     1. Find **every** occurrence of that bug class across the entire repo (Flutter `lib/`, `pwa/`, `mcp-host/`, `firebase/functions/`, `firebase/firestore.rules`, `.github/workflows/`), not just the single file mentioned.
     2. Fix all affected places.
     3. Write an automated unit, widget, or BDD regression test guarding the invariant repo-wide so it cannot silently regress.
     4. Run the relevant analyzer/test suites and report exact results before finishing.
2. **Money Integrity**: Always represent monetary amounts as integer minor units (`amountMinor`), never floating-point `double`.
3. **Shared MCP Core Parity**: Keep `mcp-tokens.ts`, `wallet-snapshot.ts`, `mcp-server.ts`, and `mcp-firestore.ts` byte-for-byte identical between `mcp-host/src/` and `firebase/functions/src/`. Follow [mcp-host/AGENTS.md](../mcp-host/AGENTS.md).
4. **Offline-First & Security**: Never bypass `AppLockGate`, never expose/decrypt `encryptedDetails` over MCP, and keep Firestore rules owner-scoped and HTTPS-only.
5. **Release Notes**: Whenever bumping the version, update `pubspec.yaml`, `mcp-host/package.json`, `CHANGELOG.md`, and `kBuiltInReleaseHistory` in `lib/src/features/updates/app_update_provider.dart`.
