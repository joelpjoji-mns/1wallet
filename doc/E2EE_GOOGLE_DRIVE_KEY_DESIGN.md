# 1Wallet — End-to-End (Owner-Blind) Cloud Encryption Design Specification

> **Status:** Proposed Design (No Code Implemented Yet)  
> **Target Storage:** Google Drive `appDataFolder` (key) + Cloud Firestore `users/{uid}/wallet_backups/chunk_N` (encrypted chunks)  
> **Scope:** Flutter app (`lib/`), Web PWA (`pwa/`), MCP server (`mcp-host/` & `firebase/functions/`), Firestore Security Rules (`firebase/firestore.rules`), Account Deletion, Offline → Google Upgrade  
> **Related Docs:** [AGENTS.md](../AGENTS.md) · [doc/SCHEMA.md](SCHEMA.md) · [mcp-host/AGENTS.md](../mcp-host/AGENTS.md) · [docs/PRIVACY_POLICY.md](../docs/PRIVACY_POLICY.md)

---

## 1. Executive Summary & Goals

This document specifies how to encrypt 1Wallet's cloud-synced ledger so that **the application owner, Firebase Console users, and the Firebase Admin SDK cannot decrypt or read idle users' wallet data**, while satisfying three strict product constraints:

1. **Owner-Blind Cloud Storage:** All ledger payloads stored in Firestore are `AES-256-GCM` ciphertext encrypted with a random 256-bit Data Encryption Key (`DEK`) that is never stored in plaintext in Firestore or on 1Wallet servers.
2. **Zero Passwords for Users:** Users do **not** invent, type, or remember any passphrase or recovery key. The `DEK` is stored in the user's own hidden Google Drive **`appDataFolder`** (via the non-sensitive `drive.appdata` OAuth scope) and cached locally in OS secure storage.
3. **MCP Works Identically for Users & AI Clients:** Same `/mcp` endpoint, same `Authorization: Bearer 1w_mcp_<tokenId>.<secret>` header format, same tool schemas, scopes, expiry, revocation, and rate limits. Existing `mcp-server.ts` business logic remains unchanged; encryption wraps only the byte boundary around GZip encode/decode, unlocked per-request in RAM via an HKDF capability-token split.

### Honest Threat Model & Terminology

| Threat / Actor | Protected? | Explanation |
| :--- | :---: | :--- |
| **Other 1Wallet users** | **Yes** | Blocked by both Firestore Security Rules (`request.auth.uid == userId`) and per-user `DEK` + `uid`-bound AES-GCM AAD. |
| **App owner / Firebase Console / Admin SDK (at rest)** | **Yes** | Owner has no access to the user's Google Drive `appDataFolder` or `wrapKey`, so `wallet_backups/chunk_N` and `mcpTokens/{id}.wrappedDek` are opaque ciphertext. |
| **Firestore database backup / leak** | **Yes** | Leaked chunks and hashed MCP tokens cannot be decrypted without each user's Drive key or live bearer token. |
| **Google (as Drive provider)** | **No** | Google hosts the user's `appDataFolder`. Standard Google Drive security applies—this is **not** hardware-bound zero-knowledge against Google itself (unlike Passkey PRF or a user passphrase). |
| **Compromised MCP server *during an active MCP call*** | **No** | When an AI client sends a bearer token, the server derives `wrapKey` in RAM for the duration of that HTTP request to execute tools. Users who **never create an MCP token** remain completely blind to the server even at runtime. |
| **Malicious app/web client update or compromised user device** | **No** | Any client code executing on an unlocked device necessarily holds the `DEK` to display and edit the wallet. |
| **Metadata / traffic analysis** | **Partial** | Firestore admins can still see `uid`, `updatedAt`, `cloudRevision`, `lastWriterDeviceId`, chunk count, approximate compressed size, MCP token metadata/timestamps/counts, and (unless minimized) `users/{uid}.email` / `displayName`. |

> **Privacy / Marketing Copy Rule:** Describe this accurately as **"Owner-blind encryption — your encryption key lives in your private Google Drive; 1Wallet servers cannot decrypt your stored wallet."** Reserve the phrase *"zero-knowledge against all providers"* only if/when an optional Passkey PRF or user-passphrase wrapper is added later.

### Explicit Non-Goals (v1)
- Replacing Google Sign-In or eliminating Google as the user's identity/Drive provider.
- Changing MCP tool behavior, schemas, or client integration flow.
- Moving the entire wallet snapshot out of Firestore (which would lose Firestore realtime listeners, `cloudRevision` atomic conflict transactions, and break MCP).
- Encrypting non-financial onboarding UX flags in `users/{uid}/discovery/intro` or public app release manifests in `appUpdates/{platform}/...`.

---

## 2. Current State Audit (Repository Inventory)

| Surface | Path(s) | Current Format | Readable by Backend Owner Today? |
| :--- | :--- | :--- | :---: |
| **Cloud wallet chunks** | `users/{uid}/wallet_backups/chunk_N` (`cloud_sync_controller.dart`, `pwa/src/lib/walletSync.ts`, `mcp-host/src/mcp-firestore.ts`) | GZip-compressed UTF-8 JSON (`Blob` / `Bytes`, 900 KiB chunks, max 960 KiB rule cap) | **Yes** (download + gunzip) |
| **User profile & sync doc** | `users/{uid}` (`buildSanitizedUserDocument` in `cloud_sync_write_guard.dart`, `walletSyncGuards.ts`, `wallet-snapshot.ts`) | Plaintext `email`, `displayName`, `authProvider`, `createdAt`, `updatedAt`, `lastWriterDeviceId`, `cloudRevision`, `ledgerVersion` | **Yes** (metadata) |
| **Legacy per-doc collections** | `users/{uid}/{accounts,categories,transactions,budgets,goals,captureCandidates,importBatches}/*` and `users/{uid}/metadata/preferences` | Plaintext JSON documents (read as Tier-2 fallback in `_fetchCloudRestoreDataFrom`) | **Yes** (if present from older installs) |
| **Unused snapshot schema** | `users/{uid}/wallets/default/...` (`firebase/firestore.rules`) | Schema allows plaintext `summary` (counts, currencies, `dateRange`); not written by Flutter, PWA, or MCP today | N/A (must stay unused or encrypted) |
| **Sensitive account fields** | `Account.encryptedDetails` (`lib/src/utils/secure_key_store.dart`) | AES-256-GCM (`v2:...`) with per-device random key in `FlutterSecureStorage` (legacy fallback formats supported) | **No** (device-only; unreadable across devices too) |
| **Local file backups** | `lib/src/data/backup_codec.dart` | AES-256-GCM + `PBKDF2-HMAC-SHA256` (600,000 iterations) for password-protected exports; `SecureKeyStore` for device backups | **No** |
| **On-device live ledger** | `lib/src/data/ledger_providers.dart` | Plaintext JSON in `SharedPreferences` (`_ledgerStorageKey`) and mirrored file `1wallet_ledger_state.json` | N/A (local device only; plaintext at rest on device) |
| **Onboarding progress** | `users/{uid}/discovery/intro` (`lib/src/features/onboarding/discovery_cloud_store.dart`) | Plaintext step/completion flags | **Yes** (non-financial) |
| **MCP bearer tokens** | `mcpTokens/{tokenId}` (`mcp-host/src/mcp-tokens.ts`, `firebase/functions/src/mcp-tokens.ts`) | Server-generated `1w_mcp_<tokenId>.<secret>`; stores `SHA-256(rawToken)` only | Token secret not stored; wallet readable via Admin SDK |
| **Account deletion tombstone** | `accountDeletionJobs/{uid}` (`firebase/functions/src/deletion-job.ts`) | Server-managed deletion job state; deletes Firestore + Auth user | N/A (needs no decryption) |
| **Google OAuth config** | `lib/src/auth/auth_controller.dart` (`google_sign_in: ^6.3.0`), `pwa/src/lib/firebase.ts` | Flutter: `scopes: const ['email', 'profile']`. PWA: `new GoogleAuthProvider()` (default scopes). | Missing `drive.appdata` |

---

## 3. Target Architecture & Data Flow

### 3.1 Separation of Key Storage & Data Storage

```mermaid
flowchart TD
  subgraph UserControl["User's Private Google Account (Owner Cannot Access)"]
    Drive["Google Drive appDataFolder\n1wallet_dek_<keyId>.json (hidden)"]
  end

  subgraph Device["User Devices (Flutter Mobile / Web PWA)"]
    Cache["OS Secure Storage / IndexedDB\n(cached DEK keyed by uid + keyId)"]
    App["1Wallet Client\n(GZip + AES-256-GCM)"]
  end

  subgraph Backend["1Wallet Firebase & MCP Host (Owner Has Admin Access)"]
    Chunks["Firestore: users/{uid}/wallet_backups/chunk_N\n(1WE1 ciphertext bytes only)"]
    Tokens["Firestore: mcpTokens/{tokenId}\n(tokenHash + wrappedDek ciphertext only)"]
    Mcp["MCP Server (handlers.ts / mcp-server.ts)\n(in-RAM unwrap per request only)"]
  end

  Drive <-->|"drive.appdata scope\n(OAuth token never sent to backend)"| Cache
  Cache <--> App
  App -->|"Encrypted 900 KiB chunks\n+ cloudRevision tx"| Chunks
  App -->|"HKDF split:\ntokenHash + wrappedDek"| Tokens
  Mcp -.->|"1. Verify authSecret hash\n2. Unwrap DEK with wrapKey (RAM only)\n3. Decrypt/run tools/re-encrypt\n4. Zero DEK buffer"| Tokens
  Mcp <--> Chunks
```

### 3.2 First-Time Encryption Setup / Migration Sequence

```mermaid
sequenceDiagram
  actor U as User
  participant App as Flutter / PWA Client
  participant Auth as Google OAuth
  participant Drive as Google Drive appDataFolder
  participant Store as Local Secure Cache
  participant FS as Cloud Firestore

  U->>App: Tap "Enable private cloud encryption"
  App->>Auth: Request incremental scope (drive.appdata)
  Auth-->>App: Short-lived Google OAuth access token (client-only)
  App->>Drive: GET files.list(spaces='appDataFolder')
  alt Existing key file(s) found for uid
    App->>Drive: GET file contents & validate JSON + keyId + uid
    Note over App: Wait for Firestore check: if Firestore already uses<br/>a specific keyId, select that exact keyId.
  else No key file exists
    App->>FS: Check if users/{uid}/wallet_backups has 1WE1 chunks
    alt Firestore already has 1WE1 chunks (CRITICAL GUARD)
      App-->>U: Abort auto-create! Try local cache self-heal<br/>or prompt explicit recovery/reset flow.
    else Legacy plaintext or empty cloud wallet
      App->>App: Generate CSPRNG 32-byte DEK & compute keyId
      App->>Drive: POST files.create(parents=['appDataFolder'], 1wallet_dek_<keyId>.json)
      App->>Drive: GET file back (verify persistence & byte-equality)
    end
  end
  App->>Store: Cache DEK keyed by (uid, keyId)
  App->>App: Encode JSON → GZip → AES-256-GCM(1WE1 header) → 900 KiB chunks
  App->>FS: Atomic cloudRevision transaction writing chunk_0..chunk_N
  App->>FS: Re-read chunks & decrypt round-trip verify
  App->>FS: Delete legacy plaintext subcollections (only after verify succeeds)
  App-->>U: Encryption active (prompt to regenerate legacy MCP tokens if any)
```

### 3.3 MCP Request Lifecycle (Unchanged External Contract)

```mermaid
sequenceDiagram
  participant Client as AI Client (Claude / etc.)
  participant API as MCP Host (handlers.ts)
  participant DB as Firestore (Admin SDK)

  Client->>API: POST /mcp\nAuthorization: Bearer 1w_mcp_<tokenId>.<secret>
  API->>API: Parse tokenId & secret; rate-limit IP & token
  API->>API: authSecret = HKDF(secret, salt, "auth")
  API->>DB: Read mcpTokens/{tokenId}
  API->>API: constantTimeEqual(SHA-256(authSecret), record.tokenHash)\nVerify active (not revoked/expired) & accountDeletionJobs absent
  alt Legacy token (no wrappedDek) AND wallet is 1WE1 encrypted
    API-->>Client: HTTP 409/412 mcp_token_upgrade_required
  else Modern wrapped token
    API->>API: wrapKey = HKDF(secret, salt, "dek-wrap")
    API->>API: dek = AES-256-GCM-Decrypt(wrapKey, wrappedDek, AAD)
    API->>DB: Version-consistent read of wallet_backups/chunk_N
    API->>API: Decrypt 1WE1 → GZip decode → JSON (in RAM only)
    API->>API: Run existing mcp-server.ts tool logic (100% unchanged)
    opt Write tool mutated ledger
      API->>API: JSON → GZip → AES-256-GCM(dek, fresh 12B nonce)
      API->>DB: Atomic cloudRevision transaction (retry reuses dek w/ fresh nonce)
    end
    API->>API: Zero dek, wrapKey, authSecret, plaintext buffers (finally)
    API-->>Client: Normal MCP JSON-RPC / REST response
  end
```

### 3.4 `CloudEncryptionState` Finite State Machine (Anti-Overwrite Guard)

Cloud uploads are **hard-blocked** in every state except `ready` (and `legacyAllowed` during Phase 2 grace period). An empty local ledger can **never** overwrite an encrypted cloud wallet while the key is loading, locked, or missing.

```mermaid
stateDiagram-v2
  [*] --> unknown
  unknown --> legacyAllowed: chunk_0 is GZip (0x1F8B) & Phase 2 grace period
  unknown --> fetchingKey: chunk_0 is 1WE1
  unknown --> legacyAllowed: no cloud wallet yet & user skipped prompt
  unknown --> ready: DEK cached locally matching chunk_0 keyId

  legacyAllowed --> awaitingDrivePermission: user taps "Enable encryption"
  awaitingDrivePermission --> legacyAllowed: user taps "Later" / denies / wrong account
  awaitingDrivePermission --> fetchingKey: drive.appdata granted (matching Google uid)

  fetchingKey --> ready: DEK loaded & verified (from Drive or local cache)
  fetchingKey --> selfHealingDrive: Drive empty, BUT local cache has matching keyId
  fetchingKey --> keyMissingOnDrive: Drive empty & no local cache (NEVER auto-create!)
  fetchingKey --> quotaFull: Drive 403 storageQuotaExceeded
  fetchingKey --> drivePermissionNeeded: Drive 401/403 revoked or missing scope
  fetchingKey --> mismatchAccount: Google account != Firebase uid
  fetchingKey --> unsupportedVersion: chunk_0 header > v1 (prompt app update)
  fetchingKey --> offlineWaiting: no network (keep local edits queued)

  selfHealingDrive --> ready: re-upload verified by read-back
  selfHealingDrive --> quotaFull: Drive full
  selfHealingDrive --> drivePermissionNeeded: scope revoked

  drivePermissionNeeded --> fetchingKey: user grants drive.appdata
  quotaFull --> fetchingKey: user frees space & retries
  mismatchAccount --> fetchingKey: user selects matching Google email
  offlineWaiting --> fetchingKey: connectivity restored
  keyMissingOnDrive --> ready: explicit user-confirmed reset from local wallet
```

---

## 4. Google Drive `appDataFolder` Specification

### 4.1 Visibility & User Experience
- Files created in `appDataFolder` are **completely hidden** from `drive.google.com` home screen, folders, Shared With Me, and Drive search.
- Users cannot accidentally drag, rename, share, or open the file in Drive.
- The only place users see 1Wallet in Drive is **Google Drive → Settings → Manage apps → 1Wallet**, showing total hidden storage (~1 KB) and a **Delete hidden app data** button.

### 4.2 Google Cloud Console & OAuth Scope Setup
1. Enable **Google Drive API** in the Firebase/GCP project (`wallet-1a5af` or active project).
2. Add scope `https://www.googleapis.com/auth/drive.appdata` under **OAuth consent screen → Scopes**.
   - **Classification:** **Non-sensitive** (requires only basic brand/app verification; **no** Restricted Scope review or annual CASA security assessment).
   - **Access level:** App can only view/manage its own hidden configuration files — never user Drive documents.
3. Verify SHA-1 and SHA-256 signing fingerprints for **every** Android keystore (debug, internal, Play App Signing release key) are registered in Firebase/GCP to prevent `403` unregistered-caller errors.
4. Register iOS reversed client ID / URL scheme (when shipping iOS) and Web authorized JavaScript origins & redirect URIs (for PWA).

### 4.3 Drive API v3 Rules & Gotchas
- **Upload:** Metadata MUST set `parents: ['appDataFolder']`. Omitting this silently places the file in the user's visible root My Drive!
- **List/Find:** Query MUST pass `spaces: 'appDataFolder'` and `q: "trashed = false and name contains '1wallet_dek_'"` with `$fields: 'files(id, name, createdTime, modifiedTime, size, appProperties)'`.
- **Never overwrite or mutate a key file in place:** Always name files append-only:
  ```text
  1wallet_dek_<keyId>.json
  ```
- **No sharing / moving:** Google rejects moving/sharing `appDataFolder` files (`notSupportedForAppDataFolderFiles`). That is desirable—it guarantees the key stays isolated to 1Wallet.
- **No Drive file deletions during normal sync:** Only delete obsolete `1wallet_dek_<oldKeyId>.json` files on explicit key rotation after all active snapshots and MCP tokens have migrated (or keep old files permanently since each is ~250 bytes, enabling rollback/recovery!).

### 4.4 Key File JSON Schema (`1wallet_dek_<keyId>.json`)

```json
{
  "format": "onewallet.e2ee.dek",
  "version": 1,
  "provider": "google_drive_appdata",
  "uid": "<firebase-uid>",
  "keyId": "<22-char base64url of first 16 bytes of SHA-256('1wallet-key-id-v1|' || dekBytes)>",
  "algorithm": "AES-256-GCM",
  "dekBase64": "<standard base64 of 32 CSPRNG bytes>",
  "createdAt": "2026-12-29T12:00:00.000Z"
}
```

- **Why derive `keyId` from `SHA-256('1wallet-key-id-v1|' || dekBytes)`?**
  - Public, deterministic, collision-resistant fingerprint (128 bits), non-reversible (does not leak `dekBytes`).
  - Two identical `DEK` files always share the same `keyId`; two different `DEK`s produced concurrently on two devices have distinct `keyId`s and never overwrite each other.
- **Validation on read:** Verify `format`, `version == 1`, `uid == currentFirebaseUid`, decoded `dekBase64` length == 32 bytes, and recomputed `keyId` matches both JSON `keyId` and filename.
- **Future pluggable `KeyProvider` abstraction:** Define a small interface (`loadKey(uid, keyId?)`, `createKey(uid)`, `listKeys(uid)`, `deleteKeys(uid)`). v1 implements `GoogleDriveAppDataKeyProvider` + `LocalSecureKeyCache`. Future optional **Passkey PRF**, **recovery code**, or **QR device-to-device transfer** can wrap/export the **exact same 32-byte `DEK`** without changing snapshot bytes or breaking MCP.

---

## 5. Cryptographic Specification & Wire Format

All three runtimes (**Flutter/Dart**, **Web PWA / Web Crypto**, **Node.js `node:crypto`**) MUST produce and accept byte-for-byte identical envelopes.

### 5.1 Snapshot Pipeline (Compress Then Encrypt)

```text
LedgerState (JSON)
  → UTF-8 encode
  → GZip compress (level default; MUST happen BEFORE encryption — ciphertext is incompressible)
  → AES-256-GCM encrypt (DEK = 32 bytes, nonce = 12 CSPRNG bytes, AAD = snapshotAad)
  → Prepend v1 binary header
  → Split into ≤ 900 KiB chunks (921,600 bytes)
  → Upload to users/{uid}/wallet_backups/chunk_0..chunk_{N-1}
```

### 5.2 Binary Envelope Format (`1WE1`, v1)

Encrypt the **entire** compressed stream as **one** AES-256-GCM payload before chunking (not independent per-chunk encryption), so truncating, reordering, or mixing `chunk_0` from revision `r` with `chunk_1` from revision `r+1` immediately fails the 16-byte authentication tag.

| Offset | Length (bytes) | Field | Value / Constraint |
| :---: | :---: | :--- | :--- |
| `0` | `4` | `magic` | ASCII `"1WE1"` (`0x31 0x57 0x45 0x31`). Unambiguous vs. GZip (`0x1F 0x8B`). |
| `4` | `1` | `version` | `0x01` (uint8). Unknown versions MUST fail with explicit *"Update 1Wallet to read this encrypted wallet"* error. |
| `5` | `1` | `cipherId` | `0x01` = `AES-256-GCM` with 12-byte nonce and 16-byte tag. |
| `6` | `1` | `keySource` | `0x01` = `google_drive_appdata` (`0x02` reserved for Passkey PRF, `0x03` for recovery/passphrase wrapper). |
| `7` | `1` | `keyIdLen` | Length of UTF-8 `keyId` bytes (for v1: `22`, bounded `8..64`). |
| `8` | `keyIdLen` | `keyId` | UTF-8 ASCII bytes of `keyId`. |
| `8 + keyIdLen` | `12` | `nonce` | Fresh CSPRNG 96-bit IV generated per upload attempt. **Never reuse a `(DEK, nonce)` pair.** |
| `20 + keyIdLen` | `C` | `ciphertext` | AES-256-GCM encrypted GZip bytes (`C == gzipped.length`). |
| `20 + keyIdLen + C` | `16` | `authTag` | 128-bit GCM authentication tag appended immediately after ciphertext. |

**Overhead:** With a 22-byte `keyId`, total header + nonce + tag overhead is exactly **58 bytes** across the entire snapshot (not per chunk).

### 5.3 Associated Data (AAD)

```text
snapshotAad = UTF-8("1wallet-snapshot-v1|" + uid + "|" + keyId + "|" + version)
```

- **Binds ciphertext to `uid`, `keyId`, and `version`:** Prevents cross-account ciphertext substitution, `keyId` swapping, and header tampering/downgrade attacks.
- **Deliberately omits `cloudRevision` from AAD:** `CloudSyncController.uploadSnapshot()`, `walletSync.ts`, and `mcp-firestore.ts` encode/compress/encrypt *before* entering the Firestore `runTransaction` callback (which resolves `nextRevision` and may retry on contention). Excluding `cloudRevision` avoids heavy crypto inside transaction retry loops and keeps the pre-transaction budget check exact. Rollback protection is enforced by the atomic `cloudRevision` + `updatedAt` check in the transaction itself.

### 5.4 Dual-Read Format Detection

```text
if bytes.length >= 4 && bytes[0..4] == [0x31, 0x57, 0x45, 0x31]:
    → Encrypted v1 envelope (decrypt with DEK for embedded keyId, then GZip decode)
else if bytes.length >= 2 && bytes[0..2] == [0x1F, 0x8B]:
    → Legacy plaintext GZip stream (GZip decode directly; only allowed during migration)
else:
    → Throw FormatException ("Unrecognized cloud backup format")
```

### 5.5 Size & Budget Guardrails
- `CHUNK_SIZE`: `900 * 1024` bytes (921,600 bytes) — strictly inside Firestore rule cap `983,040` bytes (960 KiB) in `firebase/firestore.rules`.
- `MAX_COMMIT_BYTES`: `9 * 1024 * 1024` bytes (9 MiB) — `ensureWithinCloudSyncWriteBudget()` / `assertFitsInOneCommit()` runs on `envelope.length` (compressed + 58 bytes).
- `MAX_UNCOMPRESSED_SNAPSHOT_BYTES`: `64 * 1024 * 1024` bytes (64 MiB) — enforced **after** decryption and streaming/bounded GZip inflation (prevents zip-bomb OOM).
- **Schema change required on `wallet_backups/chunk_N`?** **No** for Phase 1–3 (`isValidBackupChunk` already allows arbitrary `bytes` up to 960 KiB).
- **Warning on `users/{uid}`:** Do **not** add unvalidated fields to `users/{uid}` during rollout, because `isValidUserDocument` in `firebase/firestore.rules` uses `hasOnly(...)` and older clients reject/strip unknown fields. Keep `1WE1` + `keyId` inside `chunk_0` bytes as the single source of truth.

### 5.6 MCP Capability-Token Key Split (`wrappedDek`)

Keep the exact external token format: `1w_mcp_<tokenId>.<secret>`
- `tokenId`: **16 CSPRNG bytes** (128 bits), base64url (22 chars, URL-safe, no padding) — collision probability negligible; Firestore `create()` rejects duplicates.
- `secret`: **32 CSPRNG bytes** (256 bits), base64url (43 chars, no padding).

Key derivation (using raw 32-byte `secret` decoded from base64url):
```text
salt       = UTF-8("1wallet-mcp-v1|" + uid + "|" + tokenId)
authSecret = HKDF-SHA256(ikm = secretBytes, salt = salt, info = UTF-8("auth"),     length = 32)
wrapKey    = HKDF-SHA256(ikm = secretBytes, salt = salt, info = UTF-8("dek-wrap"), length = 32)
tokenHash  = lowerHex(SHA-256(authSecret))
```
> Note: `authSecret` and `wrapKey` are cryptographically independent; knowing `tokenHash` reveals nothing about `authSecret`, `secret`, `wrapKey`, or `DEK`.

`wrappedDek` envelope (stored on `mcpTokens/{tokenId}`):
```json
{
  "tokenScheme": "hkdf_v1",
  "dekKeyId": "<keyId>",
  "wrappedDek": "<base64(nonce[12] || ciphertext[32] || tag[16])>"
}
```
- **AAD for `wrappedDek`:** `UTF-8("1wallet-mcp-dek-v1|" + uid + "|" + tokenId + "|" + keyId)`
- **Creation request (`POST /mcpTokens`):** Client sends `{ id: tokenId, name, scope, expiresInDays|expiresInMinutes|expiresAt, tokenScheme: "hkdf_v1", tokenHash, dekKeyId, wrappedDek }`.
  - Server **never** receives `secret`, `authSecret`, `wrapKey`, or `DEK` during token creation!
  - Server uses Firestore `.create()` on `mcpTokens/{tokenId}` inside a transaction checking active/total token limits (`20` active / `50` total) and rejecting `already-exists` with HTTP `409`.
  - Validate `tokenHash` is `^[0-9a-f]{64}$`, `dekKeyId` matches `^[A-Za-z0-9_-]{8,64}$`, and decoded `wrappedDek` length is exactly `60` bytes (`12 + 32 + 16`).
- **Verification on `/mcp` request:**
  - Server **must** derive `authSecret`, verify `tokenHash` in constant time (`timingSafeEqual`), check `status == active` (not revoked/expired), and confirm `accountDeletionJobs/{uid}` does not exist **before** deriving `wrapKey` or attempting decryption!
  - Wait: also support `hkdf_v1` **and** legacy `raw_v1` (during dual-read migration only): if record lacks `tokenScheme`, verify `SHA-256(rawToken)` just like today; if the wallet is `1WE1`, return `409`/`412` (`mcp_token_upgrade_required`).
- **Optional optimization note (local verification of `rawToken`):** On write inside `mcp-firestore.ts`, after updating chunks on a retry of `WalletSyncConflictError`, reuse the decrypted `DEK` in RAM and re-encrypt the mutated snapshot with a **fresh** 12-byte random nonce.
- **Buffer hygiene:** In a `finally` block at the end of each MCP request, overwrite `Buffer` instances holding `secretBytes`, `authSecret`, `wrapKey`, and `dek` with `.fill(0)` (best-effort in JS runtime; never store them on module-level caches or global variables).

### 5.7 Local On-Device Storage (Separate Phase / Defense in Depth)
Currently `lib/src/data/ledger_providers.dart` persists full plaintext ledger JSON in `SharedPreferences` and `1wallet_ledger_state.json`.
- **Target:** Encrypt `1wallet_ledger_state.json` using the cached `DEK` (or a device-local OS-stored key for offline-only mode!) using the same `1WE1` AES-256-GCM envelope (with `context = "local"` in AAD), and **stop storing the full ledger JSON in `SharedPreferences`**.
- **Startup impact:** `loadSync(SharedPreferences)` cannot decrypt asynchronously; either keep only lightweight boot metadata (theme, lock flag, `last_active_user_id`, currency hint) in `SharedPreferences` and decrypt the ledger during async warmup in `lib/src/startup/`, showing the splash/lock screen until decrypted.
- **`Account.encryptedDetails`:** Once the `DEK` syncs across devices via Drive `appDataFolder`, optionally migrate `encryptedDetails` from device-only `SecureKeyStore` keys to the synced `DEK` so account secrets work across all of the user's own devices while remaining unreadable to the server.

### 5.8 Mandatory Cross-Runtime Test Vectors
Before shipping encryption to any user, generate and commit deterministic test vectors (fixed `DEK`, fixed `nonce`, fixed `uid`, fixed `keyId`, fixed `tokenId`, fixed `secret`, fixed plaintext JSON) tested identically in:
1. `test/cloud_sync_e2ee_test.dart` (Dart `pointycastle` / `encrypt` + HKDF)
2. `pwa/src/lib/walletCrypto.test.ts` (Browser / Node `crypto.subtle` Web Crypto)
3. `mcp-host/test/host.test.mjs` and `firebase/functions/test/mcp.test.mjs` (Node `node:crypto`)

Assertions:
- Dart encrypts → PWA decrypts → MCP decrypts → identical JSON.
- MCP encrypts (after mutation) → Dart decrypts → PWA decrypts → identical JSON.
- Tampering any 1 byte of header, `keyId`, `nonce`, `ciphertext`, `tag`, or `uid` fails authentication on all 3 runtimes.
- HKDF outputs (`authSecret`, `wrapKey`, `tokenHash`) and `wrappedDek` unwrap match byte-for-byte across Dart and Node.js.

---

## 6. Authentication & Re-Authentication Flows

### 6.1 Flutter (`google_sign_in: ^6.3.0`)
In [lib/src/auth/auth_controller.dart](../lib/src/auth/auth_controller.dart):
- **Do NOT force existing users to sign out.**
- **Existing signed-in users (incremental consent):**
  1. Reuse/maintain a single configured `GoogleSignIn` instance (or instantiate with the base scopes `['email', 'profile']`).
  2. Call `await googleSignIn.signInSilently()` to attach the cached Google session.
  3. Call `await googleSignIn.requestScopes(['https://www.googleapis.com/auth/drive.appdata'])`.
     - Android/iOS opens a native Google consent sheet requesting **only** hidden app-data access.
     - Note: Check `googleUser.authentication` after `requestScopes()` to get a fresh `accessToken` carrying the new scope.
  4. Build authenticated Drive HTTP requests via `Authorization: Bearer <accessToken>` (using existing `dio` in `pubspec.yaml` — avoids pulling in the heavy full `googleapis` package unless desired!).
- **New users:** Either request `drive.appdata` during initial sign-in (`scopes: const ['email', 'profile', 'https://www.googleapis.com/auth/drive.appdata']`) OR keep sign-in lightweight and run the incremental consent step right after sign-in during cloud-sync setup (incremental is safer because users see *why* Drive permission is asked).
- **Future `google_sign_in` v7+ note:** Upgrading from `6.3.0` to `7.x` removes `GoogleSignIn(scopes: ...)` and `requestScopes()` in favor of `GoogleSignIn.instance.initialize(...)` and `currentUser.authorizationClient.authorizeScopes([driveScope])`. Keep all Drive auth inside a dedicated `GoogleDriveAuthService` wrapper so a future plugin upgrade touches one file.
- **Caching on mobile:** Persist `(uid, keyId, dekBase64)` in `FlutterSecureStorage` (`lib/src/utils/secure_key_store.dart`), prefixed by `SHA-256(uid)` so switching accounts never collides. Once cached, daily app opens and syncs work **100% offline / without calling Google Drive API** until sign-out, cache loss, or `keyId` mismatch!

### 6.2 Web PWA (`firebase/auth` JS SDK)
In [pwa/src/lib/firebase.ts](../pwa/src/lib/firebase.ts) and [pwa/src/App.tsx](../pwa/src/App.tsx):
- Call `googleProvider.addScope('https://www.googleapis.com/auth/drive.appdata')`.
- **Existing signed-in users:** Call `reauthenticateWithPopup(auth.currentUser, googleProvider)` (or `signInWithPopup` fallback if no current user) and extract `GoogleAuthProvider.credentialFromResult(result)?.accessToken`.
- **Critical Firebase Auth Web limitation:** Firebase Auth does **NOT** persist Google OAuth **access tokens** across page reloads!
  - **Fix:** After fetching the `DEK` from Drive once, import it into Web Crypto as a **non-extractable** `CryptoKey` (`extractable: false`, `usages: ['encrypt', 'decrypt']`) and store that handle inside **IndexedDB** keyed by `(uid, keyId)`.
  - Even XSS reading raw IndexedDB cannot read the raw key bytes of a non-extractable `CryptoKey` (though XSS in-page could still call encrypt/decrypt).
  - *Exception:* When creating an MCP token in the PWA (if PWA ever supports MCP token creation), you need raw `dekBytes` to wrap into `wrappedDek` — so either keep MCP token creation in Flutter/mobile, or re-fetch from Drive via OAuth popup specifically during the rare "Create MCP token" action (never persist extractable raw bytes in `localStorage`!).
  - Do **not** hold the Drive OAuth access token in `localStorage`; discard it immediately after fetching the `DEK`.

---

## 7. Complete Phased Rollout Plan

| Phase | Goal | Ships To | Rollback Safety |
| :---: | :--- | :--- | :--- |
| **Phase 0** | GCP Drive API enabled, `drive.appdata` OAuth consent verified, SHA-1/SHA-256 fingerprints verified, `docs/PRIVACY_POLICY.md` drafted | Cloud Console | Zero user impact |
| **Phase 1** | Shared crypto envelope (`1WE1`), HKDF split, `KeyProvider`, **dual-read** (`1WE1` + legacy GZip), cross-runtime test vectors | Flutter, PWA, `mcp-host/`, `firebase/functions/` | 100% backward compatible (still writes legacy until user enables) |
| **Phase 2** | In-app upgrade prompt (**Enable now** / **Later**), Drive `appDataFolder` key creation with append-only naming + read-back verify, encrypted writes, round-trip verify, legacy plaintext cleanup, MCP `hkdf_v1` creation + legacy token regenerate prompt | Flutter, PWA, MCP host | Existing users who tap "Later" keep working; encrypted wallets verified before deleting legacy subcollections |
| **Phase 3** | New Google sign-ups and offline → Google upgrades require Drive key setup by default; update `appUpdates` minimum version check to prevent old non-dual-read clients from hitting encrypted wallets | Flutter, PWA, `appUpdates` | Old installs prompted to update cleanly instead of crashing on `1WE1` bytes |
| **Phase 4** | Encrypt local `1wallet_ledger_state.json`, remove plaintext ledger JSON from `SharedPreferences`, optionally migrate `Account.encryptedDetails` to synced `DEK` | Flutter | Local migration verified with atomic temp-file swap |
| **Phase 5** | Harden `firebase/firestore.rules` (block client writes to legacy plaintext collections after migration; enforce strict `hkdf_v1` MCP backend rules; optionally keep `users/{uid}` metadata minimal — drop `email`/`displayName` duplication if desired) | Firebase Rules & Functions | Only after telemetry confirms ~100% active clients migrated |

---

## 8. Comprehensive Edge Case & Failure-Mode Matrix

Every possible failure mode, race condition, and user scenario—along with its required handling—is cataloged below.

### A. Key Lifecycle & Multi-Device Races

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **A1** | **Simultaneous first-time enable on Device A & Device B** | Both check `appDataFolder`, see empty, generate different `DEK`s; Device B overwrites A's key file, stranding chunks A encrypts. | Store keys as **append-only** `1wallet_dek_<keyId>.json` (never overwrite). Both devices upload to Drive, then run Firestore's atomic `cloudRevision` transaction; the losing device gets `CloudSyncConflictException`, sees the winning `keyId` inside `chunk_0`, fetches `1wallet_dek_<winningKeyId>.json` from Drive, decrypts & merges, and re-uploads under the winning `keyId`. |
| **A2** | **Crash / app kill right after creating Drive key file, before uploading to Firestore** | Orphaned key file exists in Drive while Firestore is still plaintext/empty. | Completely harmless! On retry, client sees the existing `1wallet_dek_<keyId>.json` in Drive, reuses it, and completes the Firestore encrypted upload. |
| **A3** | **Crash / app kill after Firestore encrypted commit, before caching `DEK` locally or deleting legacy subcollections** | Local cache missing `DEK` and/or legacy plaintext subcollections still exist. | On next start, client detects `1WE1` header in `chunk_0`, extracts `keyId`, fetches `1wallet_dek_<keyId>.json` from Drive, caches it locally, and resumes idempotent cleanup of legacy plaintext subcollections (only when `chunk_0` is verified encrypted and readable). |
| **A4** | **Drive write reports `200 OK` but returns truncated/eventual-consistency miss** | Client encrypts Firestore with a `DEK` that didn't actually save to Drive. | **Mandatory read-back verification:** Immediately after `files.create`, call `files.get(id, alt='media')`, verify JSON schema, `uid`, `dekBase64`, and `keyId` match byte-for-byte **before** caching or encrypting Firestore. |
| **A5** | **Multiple `1wallet_dek_*.json` files exist in Drive** | Client picks the wrong `keyId` and gets GCM authentication failure. | Always treat `chunk_0`'s embedded `keyId` as authoritative when Firestore has `1WE1` chunks. If Firestore has no chunks yet, pick the earliest `createdTime` (tie-break lexicographically by `keyId`) so concurrent devices converge cleanly. |
| **A6** | **Corrupt / tampered key JSON in Drive** | App crashes or treats Drive as empty and creates a new key. | Catch parse/validation errors distinctly from *"file not found"*. Never auto-create a replacement key if any `1wallet_dek_*` file exists or Firestore has `1WE1` chunks; try local cache first (self-heal), otherwise show a clear recovery error. |
| **A7** | **Future key rotation** | Old snapshots or MCP tokens reference previous `keyId`. | Keep old `1wallet_dek_<oldKeyId>.json` files in Drive until Firestore commits under `newKeyId` and user is prompted to refresh MCP tokens; track `dekKeyId` on every `mcpTokens/{id}` record and snapshot header. |
| **A8** | **Large clock skew on user's phone** | `createdAt` string ordering wrong during multi-key tie-break. | Use Google Drive's **server-assigned** `createdTime` metadata (plus `keyId` tie-breaker), never client clock. |
| **A9** | **Non-unique / reused GCM nonce** | Catastrophic AES-GCM confidentiality/authenticity collapse. | Generate a fresh 12-byte nonce from `Random.secure()` (Dart), `crypto.getRandomValues` (PWA), or `crypto.randomBytes` (Node) on **every** encryption call—including transaction retries if re-encrypting. Never derive nonces from counters/timestamps. |
| **A10** | **Ciphertext/chunk corruption in Firestore** | Partial download or flipped bit corrupts wallet silently. | Encrypt entire gzipped stream under a single GCM tag + keep exact contiguous `index` check (`0..N-1`) in `_fetchCloudRestoreDataFrom`, `walletSync.ts`, and `mcp-firestore.ts`. Authentication failure surfaces as `CloudSyncPhase.error` and never overwrites local wallet. |

### B. Google Drive & OAuth Failure Modes

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **B1** | **User taps "Later" or dismisses consent popup** | Sync freezes or app traps user behind a blocking modal. | Keep local edits working and legacy sync active during the grace period. Record dismissal timestamp in prefs and show a subtle, non-blocking banner in Settings / Sync status to enable later. |
| **B2** | **User revokes 1Wallet's Drive access (`401` / `403 insufficientPermissions`)** | App enters infinite retry loop or assumes Drive is empty and generates a new key. | Distinguish `401`/`403` from `404`/empty list. Keep cached local `DEK` working for local reads/writes and encrypted sync if already cached; show a *"Reconnect Google Drive encryption key"* action on new devices or when key fetch fails. |
| **B3** | **User manually deletes 1Wallet's hidden app data in Google Drive Settings** | Drive returns empty list while Firestore still holds `1WE1` encrypted chunks. Auto-creating a new key would permanently strand existing cloud data! | **Hard safety invariant:** *NEVER* generate a new `DEK` when Firestore contains `1WE1` chunks. (1) If the current device still has the matching `keyId` in `FlutterSecureStorage`, **silently re-upload `1wallet_dek_<keyId>.json` to self-heal Drive** (after verifying user's Drive token). (2) If *no* device has the key anymore, show an explicit destructive recovery dialog: *"Encryption key missing from Google Drive. Replace cloud backup with this device's local wallet, or cancel."* (Require explicit confirmation; never auto-overwrite.) |
| **B4** | **User's Google Drive is 100% full (`403 storageQuotaExceeded`)** | Key creation (~250 bytes) fails on first write. | Surface a dedicated friendly error (*"Your Google Drive storage is full. Free a small amount of space and retry."*). Keep local wallet safe and do not upload encrypted chunks until Drive key write succeeds. |
| **B5** | **Google Drive API `429` rate limit / `5xx` outage / captive portal** | Migration fails mid-step or floods retries. | Apply exponential backoff with jitter (respect `Retry-After`). Because the `DEK` is cached locally after first fetch, **normal daily cloud syncs do not depend on Drive availability at all.** |
| **B6** | **Google Workspace / school / corporate account blocks third-party Drive scopes** | OAuth consent fails with `admin_policy_enforced` / `access_blocked`. | Detect and explain clearly (*"Your organization's Google Workspace policy blocks hidden app-data storage in Drive"*). Allow user to stay local/offline (or use future optional passphrase/recovery wrapper / personal Google account). |
| **B7** | **Android SHA-1/SHA-256 mismatch (`403` unregistered caller / `ApiException: 10`)** | `requestScopes` or Drive calls fail on debug, sideloaded APK, or Play App Signing build. | Register debug, CI, upload key, **and** Google Play App Signing SHA-1/SHA-256 in GCP Console; keep automated smoke test check for release config. |
| **B8** | **Drive API disabled / quota exhausted at GCP project level** | Every user fails migration with `accessNotConfigured`. | Add pre-launch verification checklist step (Phase 0) + monitor Drive API quota metrics in GCP Console. |
| **B9** | **User signed into Firebase with Account A, but cached GoogleSignIn account on OS is Account B** | Wrong Google Drive queried; key written to wrong Drive! | Always verify `googleUser.email` / `googleUser.id` matches Firebase `user.providerData` (`google.com` provider `uid`) before reading or writing `appDataFolder`, and call `googleSignIn.disconnect()`/`signOut()` on mismatch. |
| **B10** | **User changes Google account password / enables 2FA / triggers security hold** | Existing OAuth refresh token invalidated. | Existing cached `DEK` keeps syncing with Firestore unaffected; re-authentication only needed when setting up a new device or self-healing Drive. |
| **B11** | **User is offline when tapping "Enable" or opening a new device** | Network error misclassified as "no key found." | Check connectivity / handle network exceptions explicitly before any Drive key-creation decision; show *"Connect to the internet to set up cloud encryption."* |
| **B12** | **Hidden Drive app data deleted while offline → user reconnects on two devices** | Device A still has `DEK` cached, Device B doesn't. | Device A self-heals Drive by re-uploading the matching `keyId` file; Device B then fetches it cleanly on retry! |
| **B13** | **Google Drive temporarily returns stale list right after creation** | Immediate second device thinks key doesn't exist. | Wait for Firestore `cloudRevision` conflict handling (same as A1) and check `files.list` with fresh server response + `pageSize: 100`. |

### C. Migration, Compatibility & Versioning

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **C1** | **User has an old app version on Device B after Device A encrypts Firestore** | Old app sees `1WE1` bytes, fails GZip decode, shows corrupt backup error. | **Mandatory staging:** Ship **Phase 1 (dual-read)** at least one full release cycle before turning on encrypted writes in Phase 2, and enforce `minimumSupportedVersionCode` via `appUpdates` before Phase 5. Note inside migration prompt: *"Update 1Wallet on all your other devices first."* |
| **C2** | **Old client uploads legacy plaintext GZip over a `1WE1` wallet during rollout** | Wallet silently downgrades back to plaintext! | During Phase 2–4, dual-read accepts legacy GZip (so nothing breaks) and triggers a re-encrypt prompt on the upgraded client; in Phase 5, block legacy writes via minimum app version (+ optional `encryptionVersion` rule). |
| **C3** | **Legacy plaintext collections still exist alongside `1WE1` chunks** | Plaintext financial records stay exposed in Firestore even after chunk migration! | After verifying a `1WE1` snapshot download + decrypt round-trip matches, delete all legacy docs in `users/{uid}/{accounts,categories,transactions,budgets,goals,captureCandidates,importBatches}` and `users/{uid}/metadata/preferences` in bounded batches (≤ 450 deletes/batch), making deletion idempotent & retryable on failure. |
| **C4** | **Migration runs on a brand-new / empty wallet (0 transactions, 0 accounts)** | Empty-snapshot guard skips upload, leaving user un-migrated. | Allow generating & storing the `DEK` in Drive on empty wallets too, and encrypt the initial empty/default snapshot cleanly when cloud sync writes it. |
| **C5** | **Failed round-trip verify after uploading `1WE1` chunks** | Deleting legacy plaintext collections before verifying decrypt would cause total data loss. | **Hard invariant:** Never delete legacy collections or clear local state until the freshly uploaded `1WE1` chunks are fetched from `Source.server`, decrypted with the Drive-verified `DEK`, decoded, and summary counts match the pre-upload ledger. |
| **C6** | **Huge wallet near Firestore limits (9 MiB commit / 200 chunks / 64 MiB JSON)** | Encryption overhead pushes a borderline wallet past 9 MiB or 960 KiB chunk cap, or causes OOM on mobile. | Total overhead is only **58 bytes** (negligible). Enforce `ensureWithinCloudSyncWriteBudget()` / `assertFitsInOneCommit()` on the **encrypted** envelope length. Run GZip + AES-GCM inside `compute()` isolate on Flutter to prevent UI jank; check peak RAM (input JSON + GZip + ciphertext ≈ 2× compressed size + JSON). |
| **C7** | **Unknown future header version (`1WE2` or `version > 1`)** | App crashes or misreports corruption, inviting user to overwrite newer data. | Check `version` explicitly and throw an actionable `UnsupportedEncryptionVersionException`: *"This wallet was encrypted by a newer version of 1Wallet. Please update the app."* Block writes so newer data is never clobbered. |
| **C8** | **Interrupted legacy collection cleanup (crash after 200 of 600 deletes)** | Half of legacy plaintext docs remain in Firestore. | Persist `legacyCleanupPending` flag locally (keyed by `uid`), and re-run cleanup on next sync bootstrap whenever `chunk_0` is verified `1WE1` and legacy collections still contain docs (limit-1 probe). |
| **C9** | **Restore from an old plaintext local backup file (`backup_codec.dart`) into an E2EE account** | Restored plaintext state gets uploaded unencrypted. | Restore updates in-memory/local `LedgerState` normally; the next `CloudSyncController.uploadSnapshot()` automatically encrypts it using the active `DEK` before uploading to Firestore. |
| **C10** | **Rollback needed if a critical bug appears right after Phase 2 launch** | Turning off the feature flag breaks already-encrypted wallets. | Feature flag controls **only encrypted writes / upgrade prompt**, *never* dual-read! Already-encrypted wallets keep decrypting safely even if the rollout prompt is paused remotely. |

### D. Auth, Multi-Account, Offline Mode & Teardown

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **D1** | **QA email/password accounts (`signInWithEmailPassword` in `auth_controller.dart`)** | No Google account / no Drive token exists; migration deadlocks. | Detect provider (`authProvider != 'google'`). Skip Drive key prompt for email/password QA accounts (keep test-only legacy path or local-only mode), never crash trying to call `GoogleSignIn`. |
| **D2** | **Offline → Google upgrade (`lib/src/offline_mode/offline_mode_controller.dart`)** | `probeCloudWallet` / `fetchCloudWalletSnapshot` runs before `drive.appdata` is granted and fails to decrypt an existing cloud wallet during `merge` or `keepCloud`! | Insert the Drive consent + `DEK` fetch/create step into `OfflineUpgradeStage` (right after `signingIn`, before `checkingCloud`/`fetchSnapshot`). Handle user cancelling Drive consent cleanly by calling `discardUpgradeSession()` and returning safely to offline mode without touching the local wallet! |
| **D3** | **Offline wallet upgraded into an account that already has `1WE1` chunks** | User picks `merge` or `keepLocal`. | `fetchSnapshot` decrypts the existing cloud wallet with the fetched `DEK`; `keepLocal` re-encrypts the local wallet using the **same** cloud `keyId` (do NOT create a competing `keyId`!). |
| **D4** | **Sign-out and sign into a different Google account on the same device** | Account A's cached `DEK` or in-memory key leaks into Account B's session. | Store cached `DEK`s under `SHA-256(uid)`-scoped aliases (matching `SecureKeyStore._alias`). On `signOutAppSession` ([auth_session_teardown.dart](../lib/src/auth/auth_session_teardown.dart)): wipe in-memory `DEK` immediately, call `SecureKeyStore.clearMemoryCache()`, delete local session cache, and call `googleSignIn.signOut()`. *(Do NOT delete the Drive key file on normal sign-out!)* |
| **D5** | **Account deletion ([account_deletion_controller.dart](../lib/src/features/settings/account_deletion_controller.dart) & [deletion-job.ts](../firebase/functions/src/deletion-job.ts))** | Backend Admin SDK cannot delete files from the user's Google Drive, leaving orphaned `1wallet_dek_*.json` files behind. | Best-effort delete all `1wallet_dek_*.json` files in `appDataFolder` **client-side** before invoking the server deletion job (while the Google OAuth session is still valid). Do **not** block account deletion if Drive deletion fails/is revoked—instead inform the user they can also remove it under *Google Drive → Manage apps → 1Wallet*. Also delete cached local `DEK` in `FlutterSecureStorage` during local teardown. |
| **D6** | **Interrupted / resumed account deletion (`operationPending == true`)** | Firebase user or Drive token is already gone when deletion resumes. | `deletion-job.ts` needs no decryption and finishes removing Firestore + Auth. Local cleanup deletes the local `FlutterSecureStorage` `DEK` regardless of Drive reachability. |
| **D7** | **User has `AppLockGate` (PIN/biometric) enabled** | Background sync or Drive key fetch triggers unexpectedly behind lock screen, or UI flashes sensitive data during unlock. | Drive key fetch and consent popups run only when `AppLockGate` is unlocked (never behind the lock gate). Cached `DEK` never leaks decrypted ledger data before authentication completes (`AGENTS.md` invariant #4). |
| **D8** | **Two local wallets / `verifyLocalOwnership` recovery after killed upgrade** | App restarts mid-upgrade before `completeOfflineUpgrade()`. | If `users/{uid}` wallet is encrypted and local ownership is pending, wait for unlock/Drive key fetch before attempting cloud restore; keep offline wallet safe on device. |

### E. Web PWA Specifics

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **E1** | **Page refresh loses Google OAuth access token** | Firebase Auth stays signed in, but Drive token is gone → user gets popped up every reload! | Cache the fetched `DEK` as a **non-extractable** Web Crypto `CryptoKey` in IndexedDB keyed by `(uid, keyId)`. Only prompt OAuth popup when IndexedDB misses or `keyId` changes. |
| **E2** | **Browser popup blocker blocks `reauthenticateWithPopup`** | Clicking auto-migration on mount fails with `auth/popup-blocked`. | **Never** trigger OAuth popups automatically on `useEffect` page load! Always trigger from an explicit user click (e.g., *"Unlock encrypted wallet"* button). Show a clear retry button if popup is blocked or closed (`auth/popup-closed-by-user`). |
| **E3** | **Incognito / Private browsing or cleared browser site data** | IndexedDB is wiped between sessions. | User sees the one-click *"Unlock with Google"* button on next session; fetches `DEK` from Drive cleanly and unlocks. Show helpful note in private windows that unlock repeats per session. |
| **E4** | **IndexedDB unavailable / quota error (some restricted browsers / iframes)** | `DEK` caching throws during startup. | Fall back to in-memory `CryptoKey` for the current tab session without crashing, prompting once per tab load. |
| **E5** | **Multiple open PWA tabs during encryption migration / unlock** | Tab A and Tab B both show unlock prompts or race to write Drive/Firestore. | Use `BroadcastChannel('1wallet-e2ee')` (with `localStorage` event fallback for older Safari) to notify sibling tabs after unlock/migration; Firestore's `cloudRevision` transaction prevents overwrite races. |
| **E6** | **`crypto.subtle` unavailable on insecure HTTP origin** | Web Crypto API is `undefined` outside HTTPS / `localhost`. | Already HTTPS in production (`wallet-1a5af.web.app`); fail gracefully with a clear message if opened over plain HTTP LAN IP during dev. |
| **E7** | **Read-only Web Viewer (`isReadOnlyWebProvider` in Flutter Web)** | Flutter Web viewer is read-only; must still decrypt `1WE1` chunks without attempting uploads. | Flutter Web still needs the `drive.appdata` read flow (or cached `CryptoKey`) to decrypt and view the wallet, while preserving `isReadOnlyWeb` upload refusal. |
| **E8** | **Bundle size / eager import (`pwa/src/lib/firebase.ts`)** | `firebase.ts` intentionally avoids importing heavy Firestore runtime on the login screen. | Keep `walletCrypto.ts` and `driveKeyStore.ts` lazy-imported inside the signed-in workspace (matching `firestore.ts`'s pattern in `pwa/src/lib/firebase.ts`). |
| **E9** | **PWA user has `edit` capability and writes a conflict** | Conflict copy must also decrypt properly before rendering diff modal (`ConflictCloudCopy`). | Ensure `downloadSnapshot` and `claimAndWriteSnapshot` in `pwa/src/lib/walletSync.ts` both use the active `CryptoKey` and retry re-encrypts with a fresh 12-byte nonce. |
| **E10** | **CORS / Drive API call directly from browser** | Direct `fetch` to `https://www.googleapis.com/drive/v3/files` works with CORS when using a valid `Bearer` access token (no custom proxy needed!). | Call Google Drive API v3 directly from the browser so the OAuth token **never** touches any 1Wallet server! |

### F. MCP Server & AI Client Specifics

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **F1** | **Legacy MCP tokens created before E2EE** | `mcpTokens/{tokenId}` has no `wrappedDek`; cannot decrypt `1WE1` chunks. | During Phase 2 migration sheet (and inside `mcp_settings_screen.dart`), list active legacy tokens and offer a **one-tap Regenerate** button. When an AI client invokes a legacy token against an encrypted wallet, return HTTP `409` (code `mcp_token_upgrade_required`) with message: *"Your 1Wallet is now encrypted. Open 1Wallet → Settings → MCP to regenerate this token."* |
| **F2** | **Token created under `keyId_1`, later wallet re-keyed to `keyId_2`** | `wrappedDek` unwraps `DEK_1`, which fails GCM tag against `chunk_0` (`keyId_2`). | Check `record.dekKeyId != chunkHeader.keyId` before decryption and return a clean HTTP `409` (`mcp_token_key_mismatch`) instructing the user to regenerate the MCP token. |
| **F3** | **Revoked / expired / deleted-account token with a valid bearer secret** | Unwrapping `DEK` before checking status wastes work or opens side channels. | **Strict order in `handlers.ts`:** Parse → rate-limit → derive `authSecret` → constant-time `tokenHash` check → verify `active` & not expired & no `accountDeletionJobs/{uid}` → **only then** derive `wrapKey` and unwrap `DEK`. |
| **F4** | **Malformed / truncated / wrong-prefix bearer token** | Uncaught Buffer decode errors return `500` instead of `401`. | Strict regex & byte-length validation in `parseMcpToken()` (both `mcp-host/` and `firebase/functions/`), always returning `401` (never `500`). |
| **F5** | **Cross-user or cross-token `wrappedDek` replay** | Attacker swaps `wrappedDek` between two `mcpTokens` docs. | AES-GCM AAD binds `uid|tokenId|dekKeyId`; swapping causes immediate GCM auth failure (`401`/`500` safe generic error, no data leaked). |
| **F6** | **Client-side `tokenId` collision on `POST /mcpTokens`** | Overwriting another user's token doc. | Server MUST use Firestore `.create()` (fails if doc exists) — never `.set()` — returning `409` so client retries with a new 128-bit random `tokenId`. |
| **F7** | **Concurrent MCP write + phone write (`WalletSyncConflictError`)** | Retry loop reuses the same nonce with the same `DEK`! | On every retry inside `mutateWallet`, generate a **brand-new 12-byte CSPRNG nonce** before calling `AES-256-GCM`. |
| **F8** | **MCP server cold start / serverless scale-out (Vercel)** | Server can't remember keys across invocations. | Fully stateless! `wrapKey` arrives in the `Authorization` header on every single request; nothing sensitive is ever cached in globals or `/tmp`. |
| **F9** | **Secret / plaintext leakage in logs, errors, or APM** | `secret`, `authSecret`, `wrapKey`, `DEK`, or decrypted JSON ends up in Vercel Runtime Logs or Firebase Logs. | Never log `req.headers.authorization`, `req.body`, `wrappedDek`, `DEK`, or raw caught crypto exceptions. Log only sanitized error codes (using `safeErrorCode` pattern already in `handlers.ts`). |
| **F10** | **Read-only token calls a write tool** | Token holds `wrapKey` too, so could bypass write restriction if scope check were skipped! | Scope checks (`read` vs `write`) stay enforced in `mcp-server.ts` identically to today; `wrapKey` grants decryption capability, *not* authorization to bypass `record.scope`. Keep repo-wide BDD regression test covering every write tool with a read-only token. |
| **F11** | **`Account.encryptedDetails` inside MCP reads/writes** | MCP might strip or expose encrypted account secrets. | Existing `sanitizeAccountView` redaction and preservation stay untouched (even though the outer snapshot is now also encrypted). |
| **F12** | **`mcp-host/src/` vs `firebase/functions/src/` drift** | One deployment uses old crypto / breaks parity test. | Respect [mcp-host/AGENTS.md](../mcp-host/AGENTS.md): keep `mcp-tokens.ts`, `wallet-snapshot.ts`, `mcp-server.ts`, and `mcp-firestore.ts` **byte-for-byte identical** across both directories, and run `npm test` in both. |
| **F13** | **Client passes `POST /mcpTokens` without `tokenHash` / `wrappedDek` after wallet is encrypted** | Creates an unusable legacy token that silently fails on `/mcp`. | Check if `users/{uid}/wallet_backups/chunk_0` starts with `1WE1` (or require `hkdf_v1` once rolled out); reject legacy creation requests on encrypted wallets with `400`/`409`. |
| **F14** | **MCP token creation request size cap (`32_768` bytes in `handlers.ts`)** | Oversized payload rejected or abused. | `tokenHash` (64 bytes) + `dekKeyId` (22 bytes) + `wrappedDek` (80 bytes base64) adds ~200 bytes total—well inside `32_768`. Keep strict field allowlist & max lengths. |
| **F15** | **Node.js `>=24` & `jose` lockfile constraint on Vercel** | Adding new crypto npm packages breaks Vercel Rust bytecode loader (`ERR_REQUIRE_ESM`). | **Add zero new crypto dependencies on Node.js!** Use built-in `node:crypto` (`hkdfSync`, `createCipheriv('aes-256-gcm')`, `createDecipheriv`, `createHash`, `randomBytes`, `timingSafeEqual`). |

### G. Platform, Device & Local Security Edge Cases

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **G1** | **Android Keystore invalidated after biometric/PIN reset or phone transfer** | `FlutterSecureStorage.read()` throws or returns `null`. | Catch keystore exceptions cleanly, clear only the unreadable local cache entry, and re-fetch `1wallet_dek_<keyId>.json` automatically from Drive on next online session! (Do **not** lose the user's cloud wallet.) |
| **G2** | **Android Auto Backup / iOS device backup restores stale `SharedPreferences` without Keystore key** | Device has `lastCloudRevision` matching an encrypted wallet but no `DEK`. | Detect missing `DEK` during bootstrap, seamlessly fetch from Drive `appDataFolder`, and resume sync. |
| **G3** | **Screen Studio / prototype mode (`web/prototype/`)** | Prototype builds have no Google Drive OAuth token. | Provide an in-memory mock `KeyProvider` in `prototype_main.dart` so Screen Studio stays 100% functional (register any new route/banner states in `web/prototype/studio.js` and `lib/src/app/prototype_sample.dart` per `AGENTS.md` invariant #7). |
| **G4** | **Home widgets (`home_widget`), local notifications, & SMS capture** | Background tasks run while app UI is locked/cold. | Cloud encryption operates only at the sync boundary (`cloud_sync_controller.dart`). Note for Phase 4 (local at-rest encryption): ensure headless SMS capture queues raw pending items securely (or decrypts on next foreground unlock) instead of crashing when local ledger file requires async decryption. |
| **G5** | **Isolate / `compute()` performance on low-end Android phones** | Main UI thread drops frames during AES-GCM or GZip on large ledgers. | Run GZip + AES-256-GCM inside `compute()` (matching existing `_encodeCloudSnapshotData` / `_decodeGzipBytes` pattern in `cloud_sync_controller.dart`), passing `Uint8List` key bytes (no platform channels inside isolates!). |
| **G6** | **Rooted / jailbroken device** | Attacker with OS root can read app RAM/storage. | Documented out-of-scope for cloud owner-blind encryption (same limitation as any mobile finance app). |
| **G7** | **Dart dependency hygiene (`pointycastle` / `encrypt`)** | Using `encrypt` package's AES-GCM vs direct `pointycastle` quirks (padding, tag length, nonce size, AAD). | Match `SecureKeyStore._sealAuthenticated` (already proven in `lib/src/utils/secure_key_store.dart` using `encrypt` + `AESMode.gcm`), and verify exact byte layout (ciphertext + 16-byte tag, no PKCS7 padding) via cross-runtime test vectors in §5.8. Note: `pointycastle` (already in `pubspec.yaml`) also provides `HKDFKeyDerivator` + `SHA256Digest` so **zero new Dart crypto dependencies** are needed! |

### H. Privacy, Compliance, Operations & Future Evolution

| # | Edge Case | What Goes Wrong If Unhandled | Required Mitigation |
| :---: | :--- | :--- | :--- |
| **H1** | **User contacts support: "I deleted my 1Wallet app data in Drive and uninstalled the app—can you recover my transactions?"** | Owner literally cannot decrypt Firestore chunks. | Make this unmistakable in the migration sheet, Help/FAQ, and `docs/PRIVACY_POLICY.md`: *"1Wallet cannot recover your wallet if you delete 1Wallet's hidden app data from Google Drive and uninstall all devices."* |
| **H2** | **Google Play Data Safety & Privacy Policy disclosures** | Store rejection or inaccurate privacy claims. | Update `docs/PRIVACY_POLICY.md` and Play Console Data Safety form to disclose hidden Google Drive `appDataFolder` storage strictly for the user's encryption key (never shared, never accessed by servers). |
| **H3** | **Email/display name metadata in `users/{uid}`** | Even with encrypted chunks, Firestore console still displays user emails & names alongside UIDs. | Optional hardening (Phase 5): keep `users/{uid}` strictly to sync coordination (`cloudRevision`, `updatedAt`, `lastWriterDeviceId`, `authProvider`, `createdAt`) since Firebase Auth already holds identity. Verify PWA & Flutter don't depend on `users/{uid}.email`/`displayName`. |
| **H4** | **Future upgrade to true zero-knowledge against Google too (Passkey PRF / Recovery Code)** | Users who want zero trust even in Google ask for stronger protection. | Keep `keySource` byte (`0x01` Drive, `0x02` Passkey PRF, `0x03` recovery/passphrase) in the `1WE1` header and keep `KeyProvider` pluggable so a user can wrap the **exact same 32-byte `DEK`** with Passkey PRF or a printable recovery key later—zero wallet re-encryption required! |
| **H5** | **Firestore Security Rules testing & regression tests** | Subtle rule regression allows malformed writes or leaks `mcpTokens`. | Update `firebase/rules.test.mjs`, confirm `mcpTokens` stays completely client-denied (`allow read, write: if false`), and add repo-wide regression tests ensuring no code path writes unencrypted wallet data once encryption is enabled for that `uid`. |

### I. Uninstall, Reinstall, Clear Data & Device-Switch Matrix (Android, iOS & Web PWA)

Every scenario below guarantees **zero crashes, zero overwrites, zero lost data, and seamless retrieval** when signing back in with the same Google account.

| # | Scenario | Platform | What Happens to Local State & Auth | Exact Recovery Flow (Zero Data Loss) |
| :---: | :--- | :---: | :--- | :--- |
| **I1** | **Uninstall app *without* signing out → reinstall on same phone** | **Android** | Local `SharedPreferences`, `1wallet_ledger_state.json`, Android Keystore cache, and Firebase Auth session are wiped by Android uninstall (unless restored by Auto Backup). **Drive `appDataFolder` & Firestore chunks are untouched.** | User opens app → signs in with Google (Google remembers the prior `drive.appdata` grant, so typically **no extra permission screen**!) → sees `1WE1` in `chunk_0` → downloads `1wallet_dek_<keyId>.json` → caches in `FlutterSecureStorage` → decrypts & restores 100% of wallet. |
| **I2** | **Uninstall app *without* signing out → reinstall on same phone** | **iOS** | **Critical iOS behavior:** App sandbox (`SharedPreferences`, local file) is wiped, **but iOS Keychain (`FlutterSecureStorage`) persists across uninstall/reinstall!** | First verify the active signed-in Firebase `uid`. *(If a different user signs in, `SHA-256(uid)`-scoped alias prevents any cross-account access.)* If the **same** user signs back in, cached `DEK` already matches `chunk_0.keyId` for instant decrypt (falling back to Drive `appDataFolder` if Keychain was cleared). **Never skip Firebase Sign-In** just because a Keychain key survived! |
| **I3** | **Uninstall → reinstall → user denies/cancels Drive prompt → tries to add a transaction immediately** | **All** | App has an empty local ledger and no `DEK`; cloud wallet is `1WE1`. | **Hard anti-overwrite invariant:** `CloudSyncController` stays in `drivePermissionNeeded` and **refuses to upload**! New local edits stay safely queued in memory/local storage. When user later taps **Connect Google Drive**, app fetches the `DEK`, decrypts the cloud wallet, **merges** any queued local edits with the restored cloud wallet (never clobbering either side), and uploads cleanly. |
| **I4** | **User uninstalls with *unsynced* offline edits never uploaded yet** | **All** | Local-only unpushed edits cannot be recovered by any cloud app once OS erases app storage. | Mitigate before uninstall: existing foreground/debounced auto-sync (2.5s debounce) + clear sync-status indicator showing pending edits so users know when everything is safely backed up. |
| **I5** | **Android "Clear Storage / App Data" in System Settings** | **Android** | Identical to uninstall: clears `SharedPreferences`, local file, Auth, and cached `DEK`. | Same as **I1** — sign back in with Google, fetch `DEK` from Drive, decrypt & restore full wallet. |
| **I6** | **Android "Clear Cache" in System Settings** | **Android** | Only temp cache is cleared; Auth, `SharedPreferences`, and `FlutterSecureStorage` stay intact. | App opens normally, zero re-auth, zero Drive call needed. |
| **I7** | **iOS "Offload App" → tap icon to re-download** | **iOS** | OS removes binary only; documents, Keychain, and Firebase Auth stay intact. | Seamless instant reopen, zero prompts, zero data loss. |
| **I8** | **Brand-new phone via Android Device-to-Device Transfer / Google One Backup** | **Android** | `SharedPreferences` may restore stale `lastCloudRevision` **without** the hardware-bound Android Keystore `DEK`. | App detects `1WE1` chunks + missing Keystore `DEK` → automatically enters `fetchingKey` (never treats wallet as empty or corrupt!) → silently pulls `1wallet_dek_<keyId>.json` from Drive → caches under the new phone's Keystore → resumes normally. |
| **I9** | **Brand-new iPhone via iCloud Restore / Quick Start** | **iOS** | Encrypted iCloud backup restores Keychain + prefs (depending on item accessibility flags), or omits Keychain items on unencrypted iTunes backup. | Works seamlessly either way: uses restored Keychain `DEK` if valid for `uid`+`keyId`, or fetches `1wallet_dek_<keyId>.json` cleanly from Drive if absent. |
| **I10** | **App Store / Play Store in-place update over older unencrypted version** | **Android / iOS** | Firebase Auth session, `SharedPreferences`, and local wallet file **all persist untouched**. | **Zero sign-out, zero crash!** App opens straight into the user's wallet. Dual-read keeps legacy GZip syncing normally while showing the smooth non-blocking upgrade banner (*"Enable private cloud encryption"*). |
| **I11** | **Uninstall → reinstall → user forgot they had encrypted data & signs in with a *second* Google account** | **All** | Different Firebase `uid` sees its own empty cloud wallet and its own Drive `appDataFolder`. | Strict `SHA-256(uid)` cache isolation + `uid`-bound AAD means zero mixing or overwriting. Switching back to the original Google account restores the encrypted wallet cleanly. |
| **I12** | **User clears browser cookies / site data, or uninstalls & reinstalls PWA** | **Web PWA** | LocalStorage, IndexedDB (`CryptoKey`), and Firebase Auth session are wiped. | User clicks **Sign in with Google** → requests `drive.appdata` (usually silent/single click if previously granted) → downloads `1wallet_dek_<keyId>.json` → caches non-extractable `CryptoKey` in fresh IndexedDB → decrypts full wallet seamlessly. |
| **I13** | **iOS Safari tab vs. iOS "Add to Home Screen" standalone PWA** | **Web PWA (iOS)** | **iOS isolates storage between Safari and each Home Screen PWA!** Signing in / caching `CryptoKey` in Safari does **not** populate the Home Screen icon's IndexedDB. | Expected behavior: user signs in once inside the Home Screen PWA → pulls `DEK` from Drive `appDataFolder` → caches in the PWA's own IndexedDB → stays unlocked afterward. |
| **I14** | **Browser auto-evicts IndexedDB under low disk pressure (Safari 7-day ITP / mobile Chrome)** | **Web PWA** | IndexedDB `CryptoKey` disappears while Firebase Auth may or may not remain active. | App detects `CryptoKey` missing while `chunk_0` is `1WE1` → never crashes or shows empty wallet → shows one clean **"Unlock encrypted wallet"** button → click opens popup (avoiding popup blockers) → re-fetches `DEK` from Drive → resumes seamlessly. |
| **I15** | **PWA user opens app in a second browser (e.g. Chrome → Firefox / Edge / Safari)** | **Web PWA** | Each browser has separate IndexedDB. | One-click Google sign-in + Drive fetch populates that browser's IndexedDB; both browsers sync against the exact same `1WE1` Firestore chunks using `cloudRevision`. |
| **I16** | **PWA updates Service Worker / new deployment mid-session** | **Web PWA** | IndexedDB `CryptoKey` and Firebase Auth persist across SW updates. | Zero sign-out, zero re-auth; new bundle decrypts existing `1WE1` chunks seamlessly. |
| **I17** | **Uninstall on old phone → reinstall *months later* after `appUpdates` raised minimum version** | **All** | Play Store / App Store installs latest version (supports `1WE1` & `drive.appdata`). | Signs in, fetches `DEK` from Drive, decrypts all history seamlessly. |
| **I18** | **User opens app *after* reinstall with NO internet on first launch** | **All** | Cannot authenticate Google or read Firestore/Drive while offline. | Clean offline message (*"Connect to the internet to sign in and restore your cloud wallet."*). Never crashes or creates an accidental competing cloud wallet. *(Offline-only mode remains explicit via `AppMode.offline`.)* |
| **I19** | **User signs in *after* reinstall, has existing offline-mode wallet on device from trying offline first** | **All** | Device holds a `'local-user'` wallet; Google account holds a `1WE1` cloud wallet. | Handled by **D2/D3**: `OfflineModeController` grants `drive.appdata`, fetches cloud `DEK`, decrypts cloud wallet, presents **Keep Local / Keep Cloud / Merge**, and uploads under the cloud wallet's existing `keyId` — zero data loss. |
| **I20** | **User uninstalls without signing out, then installs on a *different* person's phone / factory resets old phone** | **All** | Factory reset wipes Keychain (iOS), Keystore (Android), and local files. | New device gets zero leftover local data. Old user's cloud wallet remains completely safe and encrypted in Firestore, unlocked anytime they sign into their Google account on a new device. |

### J. Zero-Sign-Out, Zero-Crash & Zero-Overwrite Migration Guarantees

These six rules are **mandatory invariants** (enforced by automated unit/BDD tests before shipping):

1. **Zero Forced Sign-Outs:**
   - **Flutter:** During Phase 2 migration, **never** call `FirebaseAuth.instance.signOut()` or `googleSignIn.signOut()` because of a missing Drive scope, cancelled popup, or expired Google access token.
     - Step 1: Try `googleSignIn.signInSilently()`.
     - Step 2: If `signInSilently()` returns `null` (common when local `google_sign_in` cache expires even though Firebase Auth stayed logged in), trigger `googleSignIn.signIn()` **without** signing out of Firebase Auth.
     - Step 3: Verify the returned Google account ID/email matches `FirebaseAuth.instance.currentUser.providerData` (`google.com`). If it doesn't match, keep the Firebase session intact and show *"Please select `<email>` to connect this wallet's backup key"* with a Retry button.
     - Step 4: Call `googleSignIn.requestScopes(['https://www.googleapis.com/auth/drive.appdata'])` to get incremental permission in place.
   - **Web PWA:** Use `reauthenticateWithPopup(auth.currentUser, googleProvider)` triggered by a user click. Catch `auth/popup-closed-by-user`, `auth/popup-blocked`, `auth/cancelled-popup-request`, and `auth/user-mismatch` **without** calling `signOut()`.
2. **Zero Silent Empty-Wallet Overwrites:**
   - `uploadSnapshot()` (Flutter), `claimAndWriteSnapshot()` (PWA), and `mutateWallet()` (MCP) are **hard-blocked** whenever the cloud wallet is `1WE1` encrypted and the matching `DEK` is not verified in memory (`CloudEncryptionState != ready`).
   - On fresh install / reinstall, `bootstrap` **must** read `chunk_0` from `Source.server` before declaring "no cloud wallet exists." A timeout, `401`/`403`, or missing key never counts as "empty wallet."
3. **Zero Partial / Unverified Migrations:**
   - Never delete legacy plaintext collections until after: (a) Drive read-back byte-equality check passes, (b) Firestore `cloudRevision` transaction commits `1WE1` chunks, and (c) re-downloading and decrypting those exact chunks from `Source.server` matches the pre-upload ledger counts.
   - Never overwrite an existing `1wallet_dek_<keyId>.json` file in Drive.
4. **Zero Uncaught Crashes:**
   - Every crypto call (`base64Decode`, `GZipDecoder`, `AES-GCM decrypt`, `HKDF`), Drive HTTP call, `FlutterSecureStorage` read/write, and IndexedDB operation is wrapped in typed error handling that transitions cleanly into an explicit `CloudEncryptionState` (never a thrown uncaught exception, never an infinite spinner, never a blank screen).
   - Malformed / truncated `1WE1` headers or unknown versions return an actionable message instead of crashing `compute()` isolates.
5. **Graceful Local-Edit Preservation During Any Failure:**
   - If Drive is unreachable, quota is full, scope is denied, or popup is blocked, the user can **always** continue reading/recording transactions locally in an already-loaded wallet. Edits remain marked dirty (`hasUnsyncedChanges = true`) and sync automatically the instant `CloudEncryptionState` returns to `ready`.
   - On a fresh reinstall where the cloud wallet couldn't be decrypted yet, any new local edits created before unlocking are preserved and **merged** (never blindly overwritten!) once unlocked.
6. **Zero Sudden Regressions for Un-Updated Devices:**
   - Phase 1 (dual-read) ships **before** Phase 2 (encrypted writes). Remote feature flags pause only *new* encrypted migrations—never dual-read—so rolling back the rollout banner never breaks already-encrypted users.

---

## 9. File-by-File Implementation Map

| Layer | Files to Create / Modify | Summary of Changes |
| :--- | :--- | :--- |
| **Flutter Crypto & Key Store** | *New:* `lib/src/cloud_sync/cloud_e2ee_envelope.dart`<br>*New:* `lib/src/cloud_sync/google_drive_key_provider.dart`<br>*Modify:* `lib/src/utils/secure_key_store.dart` | Pure Dart `1WE1` encode/decode/detect, `HKDF-SHA256` MCP key split, `keyId` computation, `KeyProvider` interface, `drive.appdata` REST client (via `dio`), `uid`+`keyId` local cache. |
| **Flutter Auth** | `lib/src/auth/auth_controller.dart`<br>`lib/src/auth/auth_session_teardown.dart` | Incremental `requestScopes(['https://www.googleapis.com/auth/drive.appdata'])`, Google-vs-Firebase account match guard, in-memory `DEK` clear on sign-out. |
| **Flutter Cloud Sync** | `lib/src/cloud_sync/cloud_sync_controller.dart`<br>`lib/src/cloud_sync/cloud_sync_metadata.dart` | Dual-read in `_fetchCloudRestoreDataFrom`, `verifyCloudBackup`, and `fetchCloudWalletSnapshot`; encrypted writes + read-back verify + legacy cleanup flag; `1WE1` conflict/missing-key state surfacing. |
| **Flutter Offline Upgrade & Deletion** | `lib/src/offline_mode/offline_mode_controller.dart`<br>`lib/src/features/settings/account_deletion_controller.dart` | Drive key setup before cloud probe/merge; best-effort client-side Drive key deletion before backend erasure. |
| **Flutter MCP Client & UI** | `lib/src/features/settings/mcp_api.dart`<br>`lib/src/features/settings/mcp_settings_screen.dart`<br>*New:* migration sheet/banner widget (+ Screen Studio registrations in `web/prototype/studio.js` & `lib/src/app/prototype_sample.dart`) | Client-side `tokenId` + `secret` generation, HKDF split, `wrappedDek` upload, legacy token regenerate banner, upgrade prompt (**Enable now** / **Later**), recovery dialogs. |
| **Flutter Local Storage (Phase 4)** | `lib/src/data/ledger_providers.dart`<br>`lib/src/startup/` | Encrypt `1wallet_ledger_state.json`, remove plaintext ledger JSON from `SharedPreferences`, handle async warmup. |
| **Web PWA** | *New:* `pwa/src/lib/walletCrypto.ts`<br>*New:* `pwa/src/lib/driveKeyStore.ts`<br>*Modify:* `pwa/src/lib/firebase.ts`<br>*Modify:* `pwa/src/lib/walletSync.ts`<br>*Modify:* `pwa/src/context/WalletDataContext.tsx`<br>*Modify:* `pwa/src/App.tsx` | Web Crypto `1WE1` + dual-read, IndexedDB non-extractable `CryptoKey` cache, explicit-click `reauthenticateWithPopup`, `BroadcastChannel` multi-tab sync, unlock UI. |
| **MCP Host & Functions** *(byte-for-byte shared files)* | `mcp-host/src/mcp-tokens.ts` ↔ `firebase/functions/src/mcp-tokens.ts`<br>`mcp-host/src/wallet-snapshot.ts` ↔ `firebase/functions/src/wallet-snapshot.ts`<br>`mcp-host/src/mcp-server.ts` ↔ `firebase/functions/src/mcp-server.ts`<br>`mcp-host/src/mcp-firestore.ts` ↔ `firebase/functions/src/mcp-firestore.ts`<br>`mcp-host/src/handlers.ts` & `firebase/functions/src/index.ts` | `hkdf_v1` validation, `.create()` collision guard, `authSecret` verify before unwrap, per-request RAM decrypt/re-encrypt (fresh nonce on retry), buffer zeroing, `409` error codes for legacy/mismatched tokens, zero sensitive logging. |
| **Rules & Docs** | `firebase/firestore.rules`, `firebase/rules.test.mjs`<br>`docs/PRIVACY_POLICY.md`, `doc/SCHEMA.md` | Phase 5 rules hardening (block legacy writes), rules emulator tests, privacy policy & schema doc updates. |
| **Tests** | `test/cloud_sync_e2ee_test.dart`, `test/cloud_sync_write_guard_test.dart`, `test/offline_upgrade_migration_test.dart`, `pwa/src/lib/walletCrypto.test.ts`, `mcp-host/test/host.test.mjs`, `firebase/functions/test/mcp.test.mjs`, plus UI matrix/design-system/Screen Studio checks | Cross-runtime test vectors, all edge cases (**A1–J6**, including uninstall/reinstall, iOS Keychain persistence, zero-sign-out incremental auth, and hard anti-overwrite guards), BDD regression tests asserting no write tool skips scope check, no plaintext written when encrypted, and zero `jose >= 6` drift. |

---

## 10. Pre-Implementation Checklist & Decisions to Confirm

Before writing any code, confirm:

1. **Migration grace period:** Should existing users be able to tap **"Later"** temporarily (Phase 2) before encryption becomes mandatory (Phase 5)? *(Recommended: **Yes** — ships safely alongside dual-read.)*
2. **`users/{uid}` metadata minimization:** Should Phase 5 also stop writing `email` and `displayName` to `users/{uid}` in Firestore (keeping them only in Firebase Auth)?
3. **MCP token creation on Web PWA:** Currently MCP tokens are managed in Flutter (`mcp_settings_screen.dart`). Confirm PWA does not need MCP token creation (so IndexedDB `CryptoKey` stays strictly `extractable: false`).
4. **Release notes & changelog (`AGENTS.md` invariant #6):** Update `kBuiltInReleaseHistory` in `lib/src/features/updates/app_update_provider.dart` when shipping each phase.
5. **Phase 4 timing:** Confirm whether local at-rest encryption (`1wallet_ledger_state.json`) and migrating `Account.encryptedDetails` should ship in a follow-up PR after cloud sync E2EE (recommended to keep PR scope tight and testable).
