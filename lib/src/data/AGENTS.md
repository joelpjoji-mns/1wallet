# `lib/src/data/` — Ledger Models, Serialization & State Providers

## 🎯 Role & Overview
This directory is the foundational domain layer of 1Wallet. It defines the core immutable financial models (`LedgerState`, `TransactionRecord`, `Account`, `Category`, `FutureGenerationRule`), codecs for serialization/deserialization, and Riverpod providers that maintain global application state.

---

## 📜 Key Files

| File | Responsibilities |
| :--- | :--- |
| `ledger_models.dart` | Core data models: `Money`, `Account`, `Category`, `TransactionRecord`, `FutureGenerationRule`, `ExchangeRateRecord`, `CaptureCandidate`, `ImportBatch`, `LedgerPreferences`, and `LedgerState`. |
| `ledger_codec.dart` | Encodes and decodes `LedgerState` to/from JSON maps, ensuring backward compatibility across schema migrations. |
| `automation_rules.dart` | Workflows `AutomationRule` model (stored in `LedgerPreferences.automationRules`) and the pure matching/apply helpers used by `LedgerController`. |
| `ledger_providers.dart` | Riverpod providers: `ledgerProvider` (`LedgerController`), `ledgerRepositoryProvider`, `ledgerLoadStateProvider`, and automatic backup triggers. `LedgerUserIdentity.localOwner` / `ownsDeviceWallet` model the offline owner. Offline lifecycle: `claimForLocalOwner`, `releaseLocalOwner`, `adoptLocalWalletForOwner`, `resetLocalWalletForCloudOwner`. |
| `ledger_merge.dart` | `mergeLedgerStates`: cloud-wins-by-id union of two same-owner wallets for the offline → Google "merge" choice. |
| `backup_codec.dart` | AES-256-GCM portable backups (PBKDF2 passphrase) and device backups. `decodeBackup(adoptAsLocalOwner: true)` re-wraps secure fields for the offline owner. `rekeyLedgerForOwner` moves a wallet to a new owner and keeps unreadable fields instead of failing. The password-protected export (`encodePortableBackup`) carries secure fields re-sealed by the passphrase so they restore on any phone; `findUnreadableSecureAccounts` names accounts whose fields cannot be opened here. The unencrypted export (`encodePlainExport`) never carries secure fields. Automatic/device backups (`encodeDeviceBackup`) restore on this phone only. `migrateLegacySecureFields` re-seals hardcoded-key fields as v2 once after load; legacy ciphertext is never written. Readers stay for every old format (portable, device v2, plain archive). Backup file names use the opaque `backupOwnerTag`, never name/email. |
| `ledger_defaults.dart` | Default seed categories, default payment methods, and initial settings for new wallets. |
| `ledger_archive.dart` | Export and import mechanisms for wallet backups, JSON dumps, and historical archives. |
| `category_taxonomy.dart` | Hierarchical category definitions, parent-child mappings, and default taxonomy trees. |
| `exchange_rate_service.dart` | FX rate fetching, local rate caching, and currency conversion math. |

---

## 🛡️ Critical Invariants & Architecture

1. **Integer Minor Units**:
   - `Money.amountMinor` is an `int`. Decimal fractions of standard currencies must never be stored as floating point numbers.
2. **Immutability & Pure Reducers**:
   - Persistence stages the mirror, commits the startup-preferred preference copy, then atomically publishes the mirror. A failed mirror publish rolls back the cache. Never publish the mirror first and leave startup choosing stale data after a crash.
   - `LedgerState` is strictly immutable. Every mutation in `LedgerController` (`addRecord`, `deleteAccount`, `updateRule`) creates a new instance via `.copyWith(...)` and marks `unsyncedChanges = true`.
3. **Double-Entry Consistency**:
   - For transfer transactions (`type == 'transfer'`), both `accountId` and `counterAccountId` must be present and distinct.
4. **Data Isolation**:
   - Backups and local JSON payloads must not store raw unencrypted master keys.
5. **Wallet Ownership (`'local-user'` vs Google uid)**:
   - `LedgerUserIdentity.isAuthenticated` means "a real Google account" and drives owner stamping and foreign-wallet detection. Do not widen it.
   - Device-capture ownership (native capture queue, spool polling, legacy capture assignment) uses `ownsDeviceWallet`, so offline mode captures like a signed-in account.
   - Secure account fields are encrypted per owner. Moving a wallet between owners must re-key them (`rekeyLedgerForOwner`).
   - An offline import is stamped `'local-user'` and never takes the backup's Google uid.
6. **Soft-Deleted Accounts Stay Out Of Lists Until Restored**:
   - `deleteAccount` keeps accounts with history as `isDeleted: true, isArchived: true`, turns their include-in-totals/reports/net-worth flags on and pauses their plans. Every write path (`upsertAccount`, imports, pickers, loan lists) must preserve `isDeleted` and never target or list deleted accounts.
   - Only `restoreAccount` (Settings → Deleted accounts) clears `isDeleted`; restored plans stay paused until the user resumes them.
   - Aggregates use `Account.countsInTotals` / `countsInReports` / `countsInNetWorth`: deleted accounts never count; archived accounts are left out of totals and net worth but still count in reports when `includeInReports` is on; active accounts count by their include flags. A deleted account's history stays in the ledger and counts again if the account is restored.
   - Hard delete is different from soft delete: `deleteAccount` soft-deletes (see above) so the account can be restored; its history is kept but excluded from aggregates while deleted. "Delete forever" in the account editor (`deleteAccountPermanently`) and in Deleted accounts (`purgeAccount`) permanently removes the account together with every transaction that touches it and its planned-payment templates (`FutureGenerationRule`s), so nothing is left in the ledger. To remove an account and its history for good, use purge, not soft delete.
   - Deletion guards must use `visiblePlansLinkedToAccount`, never raw `scheduled`/`paused` records, so hidden templates cannot block deletion.

### Budgets, goals and split transactions (wallet JSON, stable names)
Models live in `budget_goal_models.dart`. Older wallets without these keys decode to empty lists; PWA/MCP codecs must keep them as unknown fields.
- Top-level `budgets`: `[{id, categoryId (null = all spending), limitMinor (int, minor units of currency), currency (base currency when saved), rollover (bool), createdAt (ISO instant; rollover starts this month), updatedAt?}]`.
- Top-level `goals`: `[{id, name, targetMinor (int), currency, targetDate? (YYYY-MM-DD), linkedAccountId? (progress = that account balance), contributions: [{id, amountMinor (int, negative = withdrawal), date (YYYY-MM-DD), note?}], achievedAt?, notes?, createdAt}]`.
- Transaction `splits` (only written when non-empty): `[{categoryId, amountMinor (int, record amount currency), note?}]`. Only `expense`/`income` records use them; 2+ positive lines must sum exactly to `amount.amountMinor`. Balances use the record amount once; category reports and budgets use `expandSplitRecords` / `reportLinesOf` (lib/src/ledger/split_selectors.dart), which share the stored `baseAmount` across lines with integer largest-remainder rounding. `categoryId` stays the first line's category for older readers.
- Merge: budgets and goals merge by id like other records. Known limit: a cloud snapshot written by a client that drops these keys can look like a deletion in the three-way merge.

---

## 🔍 LLM / Developer Checklist

- [ ] If you add a new field to any model in `ledger_models.dart`:
  - Add it to `copyWith(...)`.
  - Add it to `toMap()` and `fromMap(...)`.
  - Provide a sensible default value in `fromMap(...)` to support reading older schema versions.
  - Update `ledger_codec.dart` tests (`test/ledger_persistence_test.dart`).
- [ ] Ensure `LedgerProvidersConfig.disableAutoBackup` is respected during unit tests to avoid file system race conditions.
- [ ] Ownership changes: run `test/offline_backup_roundtrip_test.dart`, `test/offline_upgrade_migration_test.dart` and `test/user_backup_isolation_test.dart`.
