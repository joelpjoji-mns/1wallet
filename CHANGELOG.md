# Changelog

All notable changes to **1Wallet** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

## [1.0.95] - 2027-01-01

### Added
- Web app: "Merge both" for sync conflicts, and account deletion from Settings.
- Monthly category and overall budgets with rollover, savings goals with linked balances or manual contributions, and split transaction categories.
- Account reconciliation records a dated balance adjustment and the last reconciliation time without rewriting history.
- Import/export previews support CSV, OFX/QFX and QIF, with duplicate detection and date-range or tax-deductible CSV exports.
- Local category suggestions learn from the user's own transaction history without network calls.

### Changed
- Password-protected portable backups are the primary file export; automatic backups are clearly marked as installation-bound and offline users get export reminders.
- Unencrypted exports are explicit, omit secure details, use anonymous filenames and save only to the chosen location.
- Glass appearance uses Subtle, Balanced and Vivid presets plus a device-local Reduce effects switch.
- Vercel is the only server host; Firebase Functions and the unused money package are retired without requiring a paid Firebase plan.

### Fixed
- Web category reports allocate split amounts exactly, AI category filters include split lines, and responsive web grids fit compact viewports without horizontal scrolling.
- Sync blocks unreadable local wallets, missing or corrupt cloud chunks, unsupported newer schemas and unexpectedly large automatic deletions. Verification compares canonical content and merge decisions are surfaced.
- Flutter saves preserve extension fields, merging keeps referenced accounts archived, and imports no longer depend on notes for duplicate detection.
- Plans honor manual review and inclusive end dates; final loan repayments are capped and non-zero loan balances remain visible.
- Manual exchange rates take precedence, historical reports use recorded values and integer money formatting preserves currency precision.
- Capture handles grouped/localized amounts, separates balances and card digits from spending, keeps uncertain repeats for review and retries failed saves.
- Resolved and old capture text is pruned, diagnostic text is redacted and lock-screen capture alerts omit financial details.
- Account edits preserve unrelated fields; secure details can be cleared or replaced after an unreadable-device-key warning, and save errors stay visible.
- MCP rejects invalid dates, currencies and money-creating transfers, handles supported plan schedules and preserves foreign cash amounts on edits, merges and occurrences.
- Release-note generation ignores Dart comments, rejects TODO-only notes and invalid version codes, and truncates emoji safely.
- Creating a savings goal with an initial contribution is atomic, and failed budget or goal saves remain visible in the editor.
- Local persistence commits the startup-preferred wallet copy before publishing its mirror, preventing crash-time rollback to an older copy.
- Web edits now preserve foreign cash balances, exact large form amounts and local booking dates; dialogs receive keyboard focus, and wallets pending deletion cannot reappear on refresh.
- Web and MCP metadata edits retain split lines, while incompatible split changes require the app's split editor.
- Currency totals warn when exchange rates are missing, and native widgets never present a partial total as a complete balance.
- Dates without a time zone are no longer shifted by the web app or MCP server.
- Sync keeps the correct merge base on upgraded installs.
- Captured messages awaiting review are not evicted by message bursts, and a failed Dismiss keeps its notification.
- History filters are easier to tap, and search fields focus when tapped anywhere inside them.
- Accounts no longer shows "ending in" twice next to the last four digits.
- Card details no longer wait for a running backup, so they open right after you unlock them.
- Unlocking the card on an account page also unlocks its Secure details, until you hide the card, leave the account or leave the app.
- Hiding the card also hides its custom secure fields.

### Known limitations
- Cross-client deletion tombstones and revision-bound cloud chunk rules still require a coordinated data-format rollout; large-deletion guards are not a replacement for them.
- Budgets, goals and split editing are managed in Flutter. Web and MCP preserve these fields, report split categories and reject incompatible split edits.
- Preservation of unknown fields does not yet cover every nested extension or exchange-rate field. Large controller extraction and a shared cross-language core remain future work.

## [1.0.94] - 2027-01-01

### Changed
- Cloud sync is fully automatic: conflicting uploads are three-way merged against the last synced copy and retried with backoff. The "Merge & sync now" button was removed.

### Fixed
- "Wallet changed during overwrite" no longer appears as a sync error.
- Saving a captured alert no longer flashes a red "already saved" warning.
- The island bar outline is drawn above the glass.
- Long amounts no longer overflow transaction rows on narrow screens.

---

## [1.0.93] - 2026-12-31

### Fixed
- Restored the 1.0.91 application and Spark-compatible account deletion, and fixed cloud merge conflict detection for future-generation rules.

---

## [1.0.92] - 2026-12-31

### Changed
- Restored the 1.0.88 application baseline while retaining safeguards for version-4 Android capture databases and cloud merge conflicts.
- Removed the Vercel account-deletion endpoints and MCP URL fallback; account deletion requires separately configured Firebase Functions and is unavailable on the Spark plan without an alternative endpoint.

### Fixed
- Prevented future-rule conflict detection from calling an unavailable serialization method.

---

## [1.0.91] - 2026-12-30

### Fixed
- **Ledger & recurring**: Monthly recurring plans and status changes keep their month-end anchor (31st → 28th → 31st); unchanged recurring amounts are no longer re-converted on edit; `FutureGenerationRule.copyWith` can clear optional fields; compact money rolls 999.9K over to 1M; Flutter codec drops non-string `encryptedDetails` entries.
- **Sync, capture & privacy**: Native capture spool drains once per resume; cloud sync metadata recovery keeps the device ID; copying sensitive values warns when the clipboard is not protected; silent catch blocks in Dart and Kotlin now log diagnostics.
- **Android**: App icon switching runs off the UI thread and restarts cleanly; capture notification IDs no longer collide; handled capture rows are pruned; internal deep-link routes require a per-install token.
- **Theme & optics**: Corrupt glass optics settings fall back to defaults instead of crashing; theme and optics resets ask for confirmation; refraction slider range is 0–2.0; icon, no-spend strip, tag, cash tile, card header and metric tile colours meet contrast tokens (`AppContrast`).
- **Accessibility**: Headers, close buttons and compact controls have 48dp tap targets; calculator keys, charts and edit targets have screen-reader labels; hidden amounts are announced as hidden.
- **MCP, Firebase & CI**: MCP reports its real package version and accepts only `borrowed`/`lent` loan kinds; account deletion jobs release only owned leases, require recent sign-in and are purged 30 days after completion by a daily Vercel cron (works on the Firebase Spark plan); third-party GitHub Actions are pinned to SHAs with Dependabot updates, production deploys use the `production` environment, and Gradle runs on Java 21 via `android/gradle/gradle-daemon-jvm.properties`.

---

## [1.0.90] - 2026-12-30

### Added
- **Capture Queue Cap, Synced Widget Outlines & Backup Guards (`F-26`, `F-28`, `F-30`, `F-31`, `F-33`)**: Capped SQLite `entries` at `2,000` rows in `CaptureQueue.kt` (pruning oldest non-pending/non-unassigned rows first); synced AMOLED widget surface, outline, and clamped `outlineThickness` (`0.0–3.0`) in `WalletWidgetProvider.kt`; added iterative string-aware `ensureSupportedJsonNestingDepth` (max depth `64`) before backup/archive `jsonDecode`; added `npm-audit` production dependency job to `.github/workflows/security-scan.yml`; added repo-wide regression suites (`test/p0_p1_audit_regressions_test.dart`, `test/p2_p3_audit_regressions_test.dart`, `P0P1AuditRegressionsTest.kt`, `P2P3AuditRegressionsTest.kt`).

### Fixed
- **P0/P1 Deep Audit Hardening (`F-01`–`F-23`)**: Hardened atomic ledger persistence with optimistic publish + explicit rollback on `save()` failure (preventing ghost edits while preserving rapid double-tap guards); skipped soft-deleted accounts in `fixStaleScheduledTransactions`; fixed multi-currency FX math, European decimals, statement/CSV/capture parsing (`KWD`/`CNY`/keyword bounds), offline-to-Google upgrade rollback, deletion recovery, MCP/PWA currency and cash counter-leg parity, and Android notification/battery handling (`checkBatteryOptimizationExemption` read-only guard).
- **P2/P3 Deep Audit Hardening (`F-24`–`F-35` + lease race)**: Gated `MainActivity.extractRoute` fallback routing strictly inside `onewallet` scheme; downscaled `getAppIcon` bitmaps to max `96×96` px; moved update notification ID from `99999` to `200001`; fixed `WalletWidgetConfigActivity` palette loading (`HomeWidgetPlugin` `native_widgets_v2`) and radio button null-safety; used `router.go` for `/` and `/?tab=...`; stopped granting `_authPromptGrace` during `AppLockController.disable()`, cleared snackbars when locking/backgrounding, and failed closed in `startup_state.dart` when `SharedPreferences` throws prior to ownership verification; gated hardcoded legacy key decryption behind `allowLegacyMigration: true`; adapted accent foreground contrast in `glass_effect_screen.dart`, `theme_mode_screen.dart`, and `app_kit.dart` and switched PWA cashflow colors to CSS variables; documented internal optics calibration constants; removed duplicate `Slider` `Semantics` values and enforced `48dp` tap targets on `_PresetChip` and Month start day; escaped Java `.properties` chars and scrubbed signing secrets in `if: always()` in `play-store-publish.yml`; tightened `_int`/`_nullableInt`/`AutomationRule.fromJson` to reject fractional/non-finite floats, aligned PWA `isPastLoan` (`lent` requires `principalMinor > 0`), updated `errorBuilder` theme color, wrapped `handlers.ts` deletion lease releases in lease-checked transactions, and replaced silent empty catch blocks with explicit diagnostics.

---

## [1.0.89] - 2026-12-29

### Added
- **Balance Hero Reorder Controls & Deep Audit Regression Suite (`F-39`, `F-97`)**: Added accessible `Move up` / `Move down` reorder controls to `BalanceHomeWidget`, unskipped `Widgets screen persists home widget order changes`, added `/settings/app-icon`, `/guides`, `/guides/getting-started`, and `/workflows/rule-1` to `ui_route_matrix_test.dart`, upgraded `GlassAppBar` scanning to balanced parentheses, and added `test/audit_phase2_deep_regressions_test.dart`.

### Fixed
- **Build, Security & Privacy (`F-01`, `F-08`, `F-09`, `F-43`, `F-57`, `F-81`–`F-87`, `F-104`)**: Fixed `TS2339` in PWA `TransactionModal.tsx`; added `authControllerProvider` UID scoping, `reset()`, and teardown invalidation for `mcpTokensControllerProvider`; moved `ios-release.yml` secrets into `env:` with `if: always()`/trap `.p8` cleanup; hardened `sanitizeInternalRoute` across Dart & Kotlin; blocked Web `/account/:id/secure`; added app-scoped 30s hash-checked `SecureClipboard` with Android `EXTRA_IS_SENSITIVE`; added streaming 64 MiB gzip cap in PWA `walletSync.ts`; charged `ipRateLimiter` on Functions JSON-RPC batches; enforced recent `auth_time` (<= 15m) on `write`/non-expiring MCP tokens; pinned `wallet_backups` / snapshot chunks and validated owner-only legacy collections in `firebase/firestore.rules`; added 25 MiB PDF extraction cap, strict HTTPS URL validation, `sw.js` API/`no-store` skips, and removed duplicate viewport meta in `web/index.html`.
- **Offline, Auth, Sync & Data-Loss Prevention (`F-02`–`F-07`, `F-48`–`F-61`, `F-101`)**: Made `resetLocalWalletForCloudOwner`, `adoptLocalWalletForOwner`, and `LedgerRepository.save/clear` atomic with `.bak`/`.del` rollback and dirty-flag restoration; persisted `_pendingKey = false` before `DeletionOperation.clear()` and deferred `handleSignOut()` until remote completion; checked `decoded.userId` on unsuffixed auto-backups; propagated `TimeoutException` on `signOut(rethrowOnError: true)`; cleared `SecureKeyStore` on offline sign-out; checked critical `SharedPreferences` boolean returns; fixed `detectLedgerMergeConflicts` full canonical diff, `fullSync` legacy prefs check, `verifyCloudBackup` version bracketing, bounded streaming gzip decode, async `compute(jsonDecode, ...)` in `DataBackupScreen`, and `foreignOwned` `/data-backup` & `LaunchScreen` guards.
- **Ledger Integrity & Cross-Client Math Parity (`F-10`–`F-25`, `F-89`–`F-93`, `F-100`)**: Fixed negative cash opening balance sign flip (Flutter & MCP), replaced raw `convertMoneyForDisplay` sums with `tryConvertMoney`, fixed `loan_forecast_simulator` & trend double-counting, blocked missing-FX recurring saves with `showAppConfirmDialog`, converted CSV foreign-currency rows with European decimal comma parity, preserved `baseAmount` on non-amount edits, added `AccountLoanDetails` clear flags and loan repayment currency matching, fixed `statement_parser.dart` for 0-dec `JPY` and 3-dec `KWD` (stripping date tokens for 0-dec), fixed JS-safe FNV-1a-32 archive checksums, fixed PWA negative foreign cash adjustments and `dailyCashflow` exclusions, stripped recurrence on `'once'` auto-post, preserved Jan 31 monthly anchors, unified DST-safe `calendarDaysBetween` / `addCalendarMonthsClamped`, prevented `-$0` compact formatting, guarded EMI `pow()` overflow, and warned before removing currencies in use.
- **Android Stability, Capture, Icons & Widgets (`F-26`, `F-27`, `F-33`–`F-38`, `F-62`–`F-65`, `F-73`–`F-80`, `F-103`)**: Passed `owner` through native dismissal notifications, replaced bare `.lowercase()` with `Locale.ROOT` across Kotlin capture files, added `10%` safe-zone insets on adaptive icons 51/52, added `MAIN`/`LAUNCHER` & `market://` `<queries>`, added `@drawable/ic_notification_large` to `tools:keep` and `NotificationReceiver.kt`, guarded `PlayUpdatePromptHost` & pending routes while locked, added 15s monotonic grace window for Samsung PIN fallback in `app_lock.dart`, fixed cold-launch notification route race, aligned `statement`+`balance` bill detection, fixed `MainActivity.onDestroy()` executor/listener cleanup, synced `"app"` widget theme default & `privacy_mode.v1` staleness check, capped chart bitmaps at `640px`, switched `values-v31` light splash to `#F8FAFC`, and added `AppLifecycleState.resumed` permission refreshes.
- **Theme, Optics, Layout & Accessibility (`F-28`–`F-32`, `F-40`–`F-46`, `F-66`–`F-72`, `F-94`–`F-99`, `F-102`, `F-105`)**: Calibrated Dark/Light `g1455` glass tints and non-zero Light rim sheen, removed duplicate island gradient overlay, fixed target-aware `Regular` defaults, unified Light black-alpha borders, wired live slider previews and `GlassDropdownPill` optics, replaced red `scheme.tertiary` misuse with `scheme.positive`/`scheme.warning`, fixed dynamic `mainAxisExtent` on `AppIconScreen` (eliminating `0.427px`/`2.4px` overflow), shortened `/guides` button to `'Start guide'` for `320px/200%`, unified `BottomIslandNavBar` test/prod tree, wrapped masked `PrivacyText` in `'Amount hidden'` semantics, upgraded keyboard focus & `48dp` targets on controls/sliders/cards, fixed `a11y_guidelines_test.dart` mobile widths & RTL, escaped review-queue regex chips, sanitized `debugPrint` error types, and hardened CI workflows (`pr-validation.yml`, `full-bdd-suite.yml`, `security-scan.yml`, `ios-release.yml`, `ios-unsigned-ipa.yml`, `Fastfile`).

---

## [1.0.88] - 2026-12-29

### Added
- **Adaptive & Monochrome App Icons (`P2-26`, `P1-18`)**: Upscaled all 84 `ic_alt_{bg,fg}_*.png` alternate launcher layers from `288×288` to `432×432` xxxhdpi with safe-zone insets on `51_crop_w_diagonal` and `52_crop_1_corner`, added `<monochrome>` Android 13+ themed layers to all 43 `mipmap-anydpi-v26/*.xml` icons, and generated static `192×192` `ic_notification_large.png` wired into `NotificationService.androidLargeIcon`.

### Fixed
- **Zero-Info `GlassCard` / `GlassChip` Migration (`P3-13`)**: Migrated all 12 `GlassCard` usages to `GlassContainer.card` (and updated 11 test files to `GlassContainer`) and all 6 `GlassChip` usages to `GlassToggle.button`, resolving all 38 deprecation infos from `flutter analyze`.
- **Remaining P1/P2/P3 Hardening**: Fixed untyped map decoding for `openingBalances` and `futureGenerationRules` in `ledger_codec.dart`; added explicit clear flags (`clearCreditLimit`, `clearStatementDay`, `clearDueDay`, `clearNotifyDaysBeforeDue`, `clearLastPaidBillMonth`) in `upsertAccount`; prevented `loan_repayment` edits from overwriting `repaymentStartsOn`; added `userId` binding in `backup_codec.decodeBackup`; bracketed `verifyCloudBackup` against concurrent cloud writes with a `64 MiB` uncompressed cap and safe integer sorting; added `deletionRateLimiter` to `requestAccountDeletion` and `accountDeletionStatus` in `firebase/functions/src/index.ts`; gated Android-only SMS/Notification cards in `onboarding_screen.dart` and `device_permissions_screen.dart`; checked `copyCompletion` writes and gated deletion failure stacks behind `kDebugMode`; moved `DeletionOperation.clear()` ahead of `_pendingKey = false`; enforced `--require-changelog` before boilerplate fallback in `scripts/mobile-release-notes.mjs`; upgraded `integration_test/perf_timeline_test.dart` to benchmark real `TransactionRow` rendering; and removed the `totalFindings > 0` trap in `test/liquid_glass_components_audit_test.dart`.

---

## [1.0.87] - 2026-12-29

### Fixed
- **Phase 3 Audit Hardening & Cross-Client Parity**: Fixed `matchAccountForStatement` to skip soft-deleted cards and `v2:` ciphertext `accountNumber` fields; fixed `TopCategories` subcategory bar scaling (`subAbsTotal`) and signed `+` refund display; humanized savings-rate period labels (`this month`); preserved fractional emergency cash in `LoanForecastView`; validated `cat-emi`/`cat-credit-card-payment` existence before assigning; added `_upgradeGeneration` race guard, separated flush vs network error copy, and deferred setup flag carryover in `OfflineModeController`; added `expectedOwner`/`ownsDeviceWallet` guards on `dismissCaptureFromSystemNotification`; added exponential bootstrap retry backoff (`15s * 2^shift`, capped at `240s`); removed dead `_commitTimer` fields in `glass_effect_screen.dart` & `theme_subpages.dart`; scoped `theme_mode_screen` watch via `.select((s) => s.preferences)`; restricted `AttachmentThumbnail` network images to `https://`; added `*.jks`/`*.pem`/`key.properties`/`service-account.json` to root `.gitignore`; moved Gradle `testOptions` out of `packaging`; switched `NotificationReceiver.showAppUpdateNotification` to explicit `MainActivity` intent + `VISIBILITY_PRIVATE`; deferred `MainActivity.setActiveAppIcon` restart via `Handler.post`; used Unicode rune-safe weekday labels in `native_widget_snapshot.dart`; hardened `ios-unsigned-ipa.yml` secrets via `env:` and removed `--config-only || true`; widened MCP `computeFxRate` to `1e12`, added `"lent"` loan support, blocked `void` reopening, charged `ipRateLimiter` per JSON-RPC batch item, exported PWA `isHiddenInterest()`, removed dead skipped placeholder in `backup_widgets_flow_test.dart`, and expanded version-sync checks across all 9 release files (including `pwa/package.json` & `firebase/functions/package.json`).

---

## [1.0.86] - 2026-12-29

### Fixed
- **Balance Trend Chart & Visual Polish (Screen Studio)**: Fixed duplicate Y-axis ticks (proportional flat-series padding and interval-driven `L`/`K` decimal precision) and overlapping X-axis date labels (plot-width-aware spacing, `nowIndex` collision guard, and start/end mode at `320px`) in `BalanceTrendHomeWidget`, plus luminance-aware accent swatch checkmarks, `48dp` swatch targets, `dividerTheme` zero-thickness handling, and strict custom hex validation with controller disposal.
- **Final Audit Hardening & Cross-Client Parity**: Fixed multi-currency cash pocket inspection in `foreignCurrencyExposure`, European decimal comma parsing in `parseDecimalMinorUnits`, deterministic UTC epoch fallback in `ledger_codec._date`, strict `Number.isSafeInteger` `WalletValidationError` enforcement in MCP/Functions `wallet-snapshot.ts`, `CurrencyValuesHomeWidget` finite/positive FX filtering, `exchange_rate_service` latest-state merge with `fetchNow` timestamps, `NotificationService.cancelAll()` on enabling privacy mode, batch account accumulation across SMS/notification imports, duplicate-posted-tx guard and `skipReviewed: true` on manual scans, offline sign-out error dialog, `signOut(rethrowOnError: true)` state preservation, exponential upload circuit-breaker backoff, and `android:usesCleartextTraffic="false"`.
- **Ledger Integrity & Multi-Currency Math (Audit PR 2)**: Added canonical `minorUnitsForCurrency`, `tryConvertMoney` / `tryConvertMoneyMinor` (preventing silent cross-currency raw minor-unit sums), blocked currency edits on non-cash accounts with history across Flutter & PWA, switched Dart/PWA/parser decimal inputs to exact `BigInt` math (`parseDecimalMinorUnits`), hardened `mergeTransactions` and cross-currency FX `StateError` guards, fixed loan forecast foreign conversion and cumulative interest rounding, bounded recurrence loops (`maxIterations = 5000`), and enforced `endDate`/`limit` checks and UTC preservation.
- **Offline, Auth, Sync & Deletion Atomicity (Audit PR 3)**: Eliminated stale baseline overwrite in `overwriteCloudWithLocal()`, preserved `last_active_user_id` ownership check across interrupted `keepCloud` upgrades, made `LedgerRepository.save()`/`clear()` write/delete files before prefs, handled retryable `status: 'failed'` account deletions, unified `hasWalletUserData`, guarded `CloudSyncMetadata` persistence, isolated `cloudSyncControllerProvider` from offline screens, reset `savingSelfRef` on PWA account switch, validated contiguous chunks + 64 MiB `ungzip` cap in PWA `walletSync.ts`, and confirmed online local resets.
- **Security, Lock Gate & Platform Hardening (Audit PR 4)**: Hardened route sanitization across Dart and Kotlin, deferred deep-link pushes while locked, added in-screen biometric authentication, CVV masking, and 30s clipboard auto-clear to `SecureAccountDetailsScreen`, validated `apk.fileName` and tightened `firestore.rules` (URL authority, canonical `chunk_<index>`, `discovery/intro` delete guard, bounded update lists), switched `AppLockGate` to `Offstage` to preserve drafts on `inactive`, synced cold-start `FLAG_SECURE`, prevented backup double-encryption, checked future archive versions, and added `RouteScaffold` deep-link fallback back buttons.
- **Auto-Capture, Native Widgets & Accessibility (Audit PR 5–7)**: Fixed Kotlin `normalizeAmount` (`Rs.` dot, European/Indian/zero-decimal handling, `BigDecimal`), preserved regex escape casing in `smsBlockPatterns`, shared Unicode word/phrase boundaries, amount extraction, and `last4` across receivers, recorded notification dedup only after successful spooling, enabled SQLite WAL + surrogate sanitization + 30-day dismissal pruning, capped API 31+ `RemoteViews` to 2 sizes, honored per-widget theme precedence and `FLAG_SECURE`, offloaded `MainActivity` IPC/IO off the UI thread, gated Android-only capture chrome on non-Android platforms, restored `48×48dp` tap targets on `HeaderIconButton` / `AddRecordCalcKey` / `DiscoveryCoachMark` / `AttachmentThumbnail`, fixed `merge` & `liveRegion` semantics, fixed calculator operator precedence and divide-by-zero handling, hardened `extractClientIp`, filtered dangerous keys in PWA `extraKeys`, hardened `play-store-publish.yml` and `Fastfile`, and replaced inline `SnackBar` errors with canonical `showAppConfirmDialog`.

---

## [1.0.62] - 2026-12-26

### Added
- **MCP dismiss capture candidates**: Added `dismiss_capture_candidates` write tool (and `POST /v1/capture-candidates/dismiss`) so AI clients can reject pending SMS/notification review items after recording the transaction through another channel. Paired candidates are dismissed together like the app, already-rejected IDs are idempotent, approved candidates are never touched, and unknown IDs are reported per item. Mirrored in `mcp-host/` and `firebase/functions/` with BDD coverage.

---

## [1.0.61] - 2026-12-26

### Fixed
- **MCP token cleanup compile error**: Fixed `McpTokensController.cleanupInactive()` passing `McpTokenListResult` instead of `refreshed.tokens` (and synced `maxActiveTokens`, `maxTotalTokens`, and `loaded`), backed by a behavioral unit test.
- **Code health & SDK alignment**: Wrapped single-line guard in curly braces in `cloud_sync_controller.dart`, removed orphaned `DrawerMetricCard` / `DrawerInfoChip` from `main_drawer_components.dart`, aligned root `pubspec.yaml` Dart SDK constraint to `^3.13.0` (matching vendored `g1455`), and cleaned up `const` lints in `test/ledger_merge_conflict_test.dart` and `test/tags_management_test.dart`.

---

## [1.0.60] - 2026-12-25

### Fixed
- **Conflict-safe auto-merge (H1)**: Added `detectLedgerMergeConflicts()` so automatic conflict merges refuse to silently discard concurrent edits to existing accounts, categories, transactions, or `merchantCategoryRules`, surfacing a clear review prompt instead.
- **MCP & Functions validation/parity (H2, M1–M2, M4–M5, L4–L5)**: Rejected zero-amount `adjustment` merges and fixed signed `baseAmount` sums; rejected `idempotencyKey`/`externalRef` cloning in `applyCreatePlannedPayment`; computed `fxRate` on cross-currency `applyRecordLoanRepayment`; enforced contiguous `0..N-1` backup chunk checks in `FirestoreWalletGateway.readWallet()`; stripped dangerous query keys (`__path`, `__proto__`, `constructor`, `prototype`) and array bodies in `firebase/functions/src/index.ts`; guarded `stage("failed")` on lease loss; tightened `wallet_backups` chunk cap to `960 KiB` in `firestore.rules`.
- **Sync & MCP client polish (L1–L3, L6)**: Removed disallowed legacy `users/{uid}` count reads in `_cloudWriteStateFromDocData`; drained `_pendingRemotePull` in `_restoreFromCloud()` and stopped exiting early on `updatedAt == null` when `cloudRevision` is present; refreshed `McpTokensController.cleanupInactive()` from `listTokens()`; added secret-free `config.env` template test.

---

## [1.0.59] - 2026-12-25

### Fixed
- **Release signing & metadata parity**: Fail fast on unsigned `bundleRelease` AAB builds (`ONEWALLET_REQUIRE_RELEASE_SIGNING=true`), added `ITSAppUsesNonExemptEncryption` to iOS `Info.plist`, aligned `.release-please-manifest.json`, `mcp-host/package.json`, `kBuiltInReleaseHistory`, and Play Store/Fastlane changelogs to `1.0.59+59`.
- **Regression guard**: Added automated parity test verifying `pubspec.yaml`, `mcp-host/package.json`, `.release-please-manifest.json`, and `kBuiltInReleaseHistory` versions stay synchronized.

---

## [1.0.58] - 2026-12-25

### Fixed
- **Local UI preferences no longer trigger cloud sync**: privacy mode, show-archived and home-widget layout/filter changes are per-device and no longer mark the ledger dirty.

---

## [1.0.57] - 2026-12-25

### Fixed
- **Release blockers, security and data-corruption fixes** across the Flutter app, PWA and backend services, with permanent BDD regression suites.
- **CI**: mcp-host guard no longer requires unbuilt firebase/functions output; formatted test files.

---

## [1.0.56] - 2026-12-25

### Fixed
- **Cloud auto-merge & manual Merge failing with `"Local changes are waiting to be uploaded."`**: Added `allowUnsyncedMerge: true` on `LedgerController.restoreLedgerState()` used exclusively by `_applyMergeWithCloud()` (normal unmerged restores keep the safety guard intact), added a 3-attempt live retry if a notification/SMS capture arrives mid-merge, and delayed post-conflict auto-merge so `uploadSnapshot()` finishes settling before `mergeWithCloud()` runs.
- **Simplified Sync conflict UX**: Removed the destructive **Overwrite cloud with this device** and **Use cloud copy** override buttons and conflict table from `Data & Sync`; 1Wallet now always merges changes with a single **Merge & sync now** retry action if offline.
- **`AppInlineSpinner` tiny-dot glitch**: Added `strokeCap: StrokeCap.round`, `strokeWidth: 2.5`, and a subtle translucent `backgroundColor` track ring so inline spinners across `Data & Sync` and the rest of the app always read clearly as a circular progress ring at every animation frame.
- **Redundant cloud uploads on Sync screen open / resume**: Updated `CloudSyncController.fullSync` to skip `uploadSnapshot()` when there are no unsynced local changes, the user doc already exists, and the sync was not manually triggered.

---

## [1.0.55] - 2026-12-24

### Fixed
- **AMOLED & Light/Dark header gray tint bug**: Set `backgroundColor: Colors.transparent`, `surfaceStyle: GlassAppBarSurfaceStyle.transparent`, and `automaticSurfaceVisibility: false` on both `GlassAppBar` instances (`AppHeader` and `RouteScaffold`) so `liquid_glass_widgets 1.33.0`'s new `automatic` scroll-under blur surface no longer turns the top header bar gray after navigating back from Sync or scrolling.

---

## [1.0.54] - 2026-12-24

### Added
- **MCP `idempotencyKey` / `externalRef` on `create_transaction`**: Reusing a key returns the existing record with `duplicate: true` and creates no duplicate.
- **MCP `create_transactions` bulk tool**: Batch-create up to 100 transactions in one write with per-item idempotency keys, intra-batch deduping, and optional `atomic` mode (`POST /v1/transactions/bulk`).
- **MCP `check_transaction_exists` tool**: Check `accountId` + `amountMinor` within a date window (`GET /v1/transactions/exists`).
- **MCP `record_planned_payment_occurrence` tool**: Record a cleared occurrence linked via `originalTransactionId`, auto-dedupe per cycle (`plan:<id>:<YYYY-MM-DD>`), and advance/finish the recurring plan (`POST /v1/plans/:id/record`).
- **MCP `match_account` tool**: Match accounts by last 4 digits (`cardLast4` / `accountLast4` / `name`) without ever decrypting or exposing `encryptedDetails` (`GET /v1/accounts/match`).
- **MCP `list_capture_candidates` tool**: Read pending open SMS/notification review queue items synced in the wallet snapshot (`GET /v1/capture-candidates`).

### Changed
- **MCP category validation**: `expense` and `income` strictly require an active matching `categoryId`; `adjustment` may remain category-less (validated if provided); `transfer` and `card_payment` forbid `categoryId`.
- **Read-only token enforcement BDD test**: Verified every write tool rejects read-only tokens with `insufficient_scope`.

---

## [1.0.53] - 2026-12-24

### Fixed
- **MCP Vercel runtime (`ERR_REQUIRE_ESM`)**: Updated `mcp-host/package.json` `engines.node` from `"22.x"` to `">=24"` so Vercel stops overriding Project Settings (`26.x`) back to Node 22, fixing `jwks-rsa` → `jose` `ERR_REQUIRE_ESM` 500 crashes while keeping `firebase-admin@^14.7.0`.
- **Cleaner MCP error messages**: Replaced raw Dio `validateStatus` exception text on HTTP 5xx/401/403 responses with concise user-friendly messages in `HttpMcpTokensApi._rethrowDio`.

---

## [1.0.52] - 2026-12-24

### Fixed
- **Feature Guides crash fix**: Replaced nested `ListView` inside `RouteScaffold` with `scrollView:` in both `FeatureGuidesScreen` and `FeatureGuideDetailScreen` to eliminate unbounded viewport crashes when opening **Settings → Feature guides & workflows**.
- **Duplicate key regression (`liquid_glass_widgets 1.33.0`)**: Worked around `GlassGroupedSection` duplicating child `LocalKey`s onto `InheritedGlassSectionRow` inside `AppGroupedSection`, restoring reliable Settings, MCP, and offline sign-out interactions.
- **Narrow-phone loan card overflow**: Wrapped right-side loan amount metadata in `Flexible` so cards fit cleanly at 360px widths without horizontal `RenderFlex` overflow.
- **Removed leftover `Resume your guide` tile**: Cleaned up the remaining tour-resume control and unused imports from `SettingsScreen`.

### Changed
- **Documentation & CI modernization**: Overhauled `README.md` with official Google Play badge, updated workflows, layered Mermaid system architecture, and core directory structure; upgraded GitHub Actions across all 6 workflows to Node 24-compatible major versions.

---

## [1.0.51] - 2026-12-24

### Changed
- **Multi-track Google Play release pipeline**: 4-stage `play-store-publish.yml` workflow with dynamic run titles, preflight release notes generation, verification suite, signed AAB build with SHA-256 checksum, and atomic upload to `production`, `beta` (open testing), `alpha` (closed testing), and `internal` (internal testing).
- **README badges**: Added **Download it on Google Play** badge, fixed the Play Store workflow status badge, and removed the missing License badge.

---

## [1.0.50] - 2026-12-24

### Added
- **Dedicated inline Feature Guides & Workflows (`/guides` and `/guides/:guideId`)**: Interactive step-by-step walkthrough pages with Play/Pause auto-play, progress bar, isolated sample UI preview cards, and direct **Open in app** links.
- **Automatic always-merge Cloud Sync**: Concurrent edits between phone, web, and MCP now automatically merge via `mergeLedgerStates` (union by ID) instead of getting stuck on conflict prompts, plus a **Merge both copies** fallback button in Sync Details.
- **MCP per-token rate limiting**: Added a sliding-window limiter (`120 req/min`, HTTP `429` with `Retry-After: 60`) on `/mcp`.

### Changed
- **Mandatory first account during onboarding**: Removed **Skip for now** and disabled **Looks good** until at least one account is added.
- **Removed startup & replay tours**: Eliminated welcome pop-ups, `DiscoveryOverlay`, and **Replay the tour** while preserving Feature Guides & Workflows.
- **Removed Import Statement feature**: Dropped `/import-statement` and its UI links in favor of MCP-driven statement imports.
- **Strict MCP schema & validation**: `categoryId` is mandatory for `expense`, `income`, and `adjustment` (forbidden for transfers/card payments); cross-currency transfers compute/return `fxRate` and `counterFormattedAmount`; unknown fields are rejected; enriched descriptions across `create_transaction`, `update_transaction`, and `list_categories`.
- **Settings UI cleanup**: Renamed **Sync details & conflict resolution** to **Sync details**, and updated feedback/diagnostics labels from **Joel** to **admin** / **Admin**.
- **System-wide dependency upgrades**: Upgraded 47 Flutter packages plus `firebase-admin@14.7.0`, `firebase-functions@7.4.1`, `firebase@13.5.1`, `vite@8.4.6`, and `typescript@7.1.2` across `mcp-host`, `firebase/functions`, `pwa`, and `firebase` — reaching **0 vulnerabilities** across all four JS workspaces.

### Security
- Tightened Firestore `appUpdates` URL rules to require `https://` and removed stale `'statement-import'` from discovery allowlist.
- Added `android:permission="android.permission.BROADCAST_SMS"` to Android `SmsReceiver`.
- Changed legacy decryption failure logging in `SecureKeyStore` to log error `runtimeType`.

---

## [1.0.49] - 2026-12-24

### Added
- **MCP `merge_transactions` tool & REST route (`POST /v1/transactions/merge`)**: Merge two or more non-transfer transactions from the same active account and currency into a single record while preserving exact ledger math, tags, attachments, and category validation.

### Changed
- **Thorough MCP write validation**: Enforced strict validation across `create_transaction`, `update_transaction`, `delete_transaction`, `merge_transactions`, `create_planned_payment`, `record_loan_repayment`, `create_account`, and `update_account` — including category existence/archive/kind checks (`income` vs `expense`, disallowed on transfers), active/non-archived account checks, `credit_card` enforcement for `card_payment`, 3-letter ISO currency matching, explicit FX rate/amount checks for cross-currency transfers, safe integer amounts, strict ISO-8601 dates, and tag/field bounds.

## [1.0.48] - 2026-12-19

### Fixed
- **Android LaunchTheme edge-to-edge XML**: Set `android:windowDrawsSystemBarBackgrounds` to `true` across `values`/`values-night`/`values-v31`/`values-night-v31` `styles.xml` and replaced deprecated `shortEdges` with `always` in `values-v31` and `values-night-v31` for Android 15+ compatibility.

## [1.0.47] - 2026-12-19

### Fixed
- **Android edge-to-edge display**: Enabled `enableEdgeToEdge()` in `MainActivity.kt`, `WindowCompat.enableEdgeToEdge(window)` in `WalletWidgetConfigActivity.kt`, `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` in `lib/main.dart`, and removed deprecated `statusBarColor`/`navigationBarColor` attributes from widget themes.
- **PWA lint & Flutter test suite parity**: Resolved `oxlint` React render purity warnings in `pwa/src/pages/HomePage.tsx` and `pwa/src/pages/PlannerPage.tsx`, and updated 5 stale Flutter tests so the full suite passes.

## [1.0.46] - 2026-12-11

### Fixed
- **MCP Server balance calculation parity (`wallet-snapshot.ts`, `mcp-server.ts`)**: Ported Dart's exact `incomeTypes`, `expenseTypes`, `transferTypes`, `cardPaymentType`, and `debitsSourceAccount` from [ledger_selectors.dart](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/ledger/ledger_selectors.dart) so `fee`, `interest_out`, `lent`, `investment_buy`, `interest_in`, `cashback`, `borrowed`, and `investment_sell` transactions are accounted for accurately across bank accounts, credit cards, and loans.
- **MCP Server FX lookup & Net Worth parity**: Updated `ExchangeRateRecord` and `rateBetween()` to read snapshot `{base, quote, rate, asOfDate, updatedAt, provider}` records (fixing multi-currency Cash balances and net worth conversion) with Dart's base-currency multi-hop and inferred-rate fallbacks, and excluded `isArchived` accounts from `computeNetWorth()` so `get_wallet_summary` reconciles with `list_accounts`.

## [1.0.45] - 2026-12-11

### Added
- Connected the live **1Wallet MCP & Token API** backend (`mcp-host/` on Vercel) so **Settings → AI & integrations → MCP server** works end-to-end on Android and Firebase Hosting Web without requiring Firebase Blaze billing.

### Fixed
- Added `https://*.vercel.app` to Firebase Hosting CSP `connect-src`, pinned `mcp-host` to Node 22 LTS + `firebase-admin@^13.8.0`, and wired `MCP_BASE_URL` into release builds.

## [1.0.44] - 2026-12-10

### Added
- Added **MCP server** management in **Settings → AI & integrations** (`/settings/mcp`) allowing signed-in users to create per-user **Read-only** or **Read & write** API tokens with working expiration (`1 hour`–`1 year`, `Never`, or custom date/time), instant revocation, cleanup, and copyable MCP JSON setup snippets.
- Implemented Firebase Cloud Functions endpoints (`mcpTokens` and `mcp`) supporting Streamable HTTP MCP JSON-RPC 2.0 and companion `/v1/*` REST routes over Cloud Sync GZip snapshots with SHA-256 token hashing, enforced expiry, scope checks, account deletion fencing, and Firestore rules locking down `/mcpTokens`.

### Fixed
- New loans created in **Loans** now default to `showOnHome: true` with Account visibility toggles so they appear on Home and Accounts automatically.
- Added permanent **Delete loan** flows in both `LoanDetailView` and `LoanForm` (with `confirmAndDeleteAccountPermanently` cleanup across loan accounts, `'finished'`/scheduled/paused EMI plans, dangling `repaymentSourceAccountId`, and `loanPriorityIds`), fixed cross-currency EMI conversion, prevented closed-loan paused EMI duplication, and fixed **Manage** navigation for `overdraft` accounts.

## [1.0.43] - 2026-12-06

### Changed
- Removed all sync status, pending, and stale sync banners above and inside the Home Balance tile (`HomeScreen` and `BalanceHomeWidget`), keeping sync controls cleanly in Settings and Data & Sync.
- Unified account **Archive** and **Soft Delete** into a single **Archive / Unarchive** action (keeping historical records in History and Reports while excluding balances from Total Balance and Net Worth) plus a **Delete account** dialog with checkboxes to choose whether to delete associated transactions, planned payments, and linked loan records (`Settings > Deleted accounts` is now shown only if legacy soft-deleted accounts exist).
- Reorganized `SettingsScreen` into logical sections (General & Appearance, Accounts & Workspace, Privacy & Security, Notifications, Data & Backups, Updates & Support) and added **Balance out opening balances** in both the Account Editor and Settings to convert non-zero opening balances into Uncategorized (Miscellaneous) balancing transactions one day before each account's earliest transaction without changing active balances.

### Fixed
- Excluded archived accounts (`isArchived`) from `countsInTotals` and `countsInNetWorth` while keeping `countsInReports` intact, and fixed `countsInReports` / `countsInTotals` / `countsInNetWorth` for deleted accounts.
- Fixed History's monthly `Balance` (`_monthlyStatsProvider`) leaking `void` transactions into running balances and missing `Cash` multi-currency opening/source balances so it matches `totalBalance`.
- Fixed `Filtered Total` (`_transactionsFlowProvider`), `flowForPeriod`, `SavingsRateHomeWidget` (`Net Saved`), and `CalendarScreen` net totals to consistently respect `account.countsInReports` / `countsInTotals`, skip `finished` and excluded records, and convert amounts using the active display currency rate.
- Fixed cross-device `"two different versions"` sync conflicts caused by local UI preferences (privacy mode, archived toggle, glass settings, home widget filters) or background startup maintenance marking the wallet unsynced; only ledger/synced data changes now set `has_unsynced_changes`, and real-time remote updates arriving during a Web pull are queued instead of dropped.

## [1.0.42] - 2026-12-06

### Fixed
- Hard delete now actually deletes: "Delete forever" in the account editor permanently removes the account together with all of its transactions and planned-payment templates, so a hard-deleted account no longer counts in totals, reports or net worth. The existing "Delete account" action still soft-deletes (restorable from Settings > Deleted accounts), and "Delete permanently" there now also removes planned-payment templates.
- `purgeAccount` now also removes the purged account's planned-payment templates (`FutureGenerationRule`s), so a purged account cannot regenerate planned payments afterwards.

## [1.0.41] - 2026-12-06

### Changed
- Removed the top Home screen `"Synced"` status bar when synced cleanly (and during routine background checks), keeping the Home banner visible only for `"Sync failed"` errors, conflicts, or pending uploads while `"Sync now"` remains available in Settings and Data & Sync.
- Made Google-signed-in Web sessions strictly pull-only / read-only (`isReadOnlyWebProvider`, `CloudSyncState.isReadOnly`, `LedgerController` mutation guard, and hidden add FAB / exchange-rate refresh writes), preventing stale browser caches from triggering two-version cloud sync conflicts against Android while keeping offline local-only Web mode editable.
- Switched Firebase Hosting (`wallet-1a5af.web.app`) from the separate React PWA to the unified Flutter Web build (`build/web` via `scripts/build-web.ps1` and `firebase.json`), so Web serves the exact same Flutter UI as Android.
- Updated web authentication (`AuthRepository`) to use `FirebaseAuth.instance.signInWithPopup` / `reauthenticateWithPopup`, disabled QA email/password shortcuts on `kIsWeb`, added `kIsWeb` safety guards in notifications, app lock, receipt OCR, and hardware-encrypted account details, and added a self-unregistering cleanup service worker (`web/sw.js`) for returning browsers.

### Fixed
- Kept the floating `BottomIslandNavBar` visible in `MainShell`'s wide/desktop layout (`>= 800px`) alongside the sidebar so desktop Web and PWA windows preserve the same bottom island navigation as Android.
- Added `https://*.googleusercontent.com` to Firebase Hosting's `connect-src` CSP (`firebase.json`) so Google profile avatars load cleanly under Flutter CanvasKit XHR image fetches without CSP errors.
- Guarded `BottomIslandNavBar` and `MainShell` against reading `PageController.page` while `positions.length != 1` (and keyed `_mainBody` for breakpoint reparenting), eliminating transient `Bad state: Too many elements` errors on mobile Web and breakpoint resizes.

## [1.0.40] - 2026-12-06

### Fixed
- Fixed cross-client cloud sync stalls caused by merging updates over legacy unallowed user-document keys (`transactionCount`, `accountCount`, `latestTransactionAt`), stale cached Firestore reads in both Flutter and the PWA, and dropped local edits after transient PWA upload failures.
- Added honest sync status indicators, last-synced timestamps, manual `"Sync now"` actions on Home and Settings, plain-language sync error explanations, explicit stale badges when totals may be behind cloud, and reconnect/resume sync retries in both Flutter and the PWA.
- Aligned PWA `finished` transaction status, `card_payment` cashflow exclusion, deleted-history account inclusion, and service-worker app-shell network-first loading with the Flutter ledger.

## [1.0.39] - 2026-12-05

### Added
- Added Android Notification Access (`Auto-Capture (Notifications)`) setup and confirmation prompt in `PermissionsSetupScreen`, plus a `Notification capture` status and action card in `DevicePermissionsScreen`.
- Added `AutoCaptureHubScreen` on `/auto-capture` so **Auto Capture** opens a hub page with dedicated links to **SMS Auto-Capture** (`/import-sms`), **Notification Auto-Capture** (`/notification-capture`), and capture tools.

### Changed
- Removed **Categories**, **Widgets**, and **Import statements** from `AppMainDrawer` and exposed **Categories**, **Dashboard widgets**, and **Import statements** inside **Settings** (`Workspace & organization` and `Data & imports`).

## [1.0.38] - 2026-12-05

### Fixed
- Retired the legacy Android background update worker in `NotificationReceiver` (`MainActivity`, `NotificationReceiver`, `SmsReceiver`) so Google Play Store builds (`PlayStoreUpdateService`) never poll the legacy `appUpdates/android/channels/stable` channel or display false `"Update Available"` top notifications.
- Removed the redundant `AppPanel` wrapper around the `"Use offline"` button on `LoginScreen` (preventing an opaque near-black pill behind it on AMOLED and nested glass shader artifacts during fade-in) and smoothed the lower ambient glow in `LaunchBackdrop`.
- Fixed `OfflineModeSheet` visual issues: removed the sharp 90° inner rectangle inside the rounded checkbox card, pinned the header and action buttons cleanly on compact `320x568` screens with a dedicated right scrollbar gutter, added `Semantics(liveRegion: true)` for inline errors, and strengthened primary `Continue offline` button contrast in Light theme.

## [1.0.37] - 2026-12-05

### Fixed
- Preserved saved `Charged` and `Received` equivalent amounts when editing existing foreign-currency transactions and cross-currency transfers instead of overwriting them with live exchange rates, and scaled them proportionally if only the primary amount is edited.
- Exposed the source account's `Charged` field when entering or editing cross-currency transfers in the destination or a third currency so the main account updates reliably, and switched the displayed currency pill to match the active `Charged` or `Received` field.
- Evaluated pending calculator expressions (`+`, `-`, `x`, `/`) on `Charged`/`Received` fields upon saving, guarded against saving zero-amount foreign entries, and prevented `"To account"` labels from wrapping on compact 320dp screens.
- Fixed cross-currency `card_payment` and `loan_repayment` destination balance calculations (`counterDelta`) and `AddRecordScreen` saving without requiring a manual category.
- Fixed single-currency cash accounts ignoring custom `Charged` amounts, stale inverse exchange rates shadowing newer manual rates, and missing-rate currency fallbacks in transaction/capture/recurring writes.

## [1.0.36] - 2026-12-04

### Changed
- Set **Regular** as the default liquid glass finish across all surfaces.
- Renamed **Workflows** to **Automations** in the navigation drawer.
- Compacted vertical padding and spacing in the Home Balance tile and its Income/Expense panels by 25% without changing text sizes.
- Removed the duplicate delete button from the Account Detail header (the bottom Danger Zone Archive/Delete controls remain).

### Fixed
- Overhauled SMS and notification capture parsing and account matching: added Monzo's `co.uk.getmondo` package ID, preserved app package/name and SMS sender metadata, filtered generic financial stop-words (`card`, `account`, `bank`, etc.) so notifications like `"on your card today"` never falsely match unrelated accounts such as `Oyster Card`, fixed merchant extraction before colons and English stop-phrases, stripped balance/limit clauses before amount extraction, prioritized `"sent you"` P2P income detection, and prevented two-leg transfer SMSes from swallowing each other as duplicates.
- Added single-message `From → To` transfer detection in the parser and Review Queue.
- Filtered zero-net tags out of the Tag Breakdown widget and native Android tag cloud snapshot.
- Fixed the App updates & version checking `CircularProgressIndicator` stretching into an oval inside `AppGroupedTile`.

## [1.0.35] - 2026-12-04

### Removed
- Removed the top-of-screen `MaterialBanner` feedback popup (`showAppSnackBar`) and its Dismiss button across all screens, so dismissing items, saving settings, or deleting records completes quietly without an alert banner under the header.

## [1.0.34] - 2026-11-30

### Changed
- Redesigned all 18 Android launcher widgets with native, responsive text and layouts, coordinated light/dark styling, useful size-dependent detail, and real Add expense, Income, Scan and Review actions.
- Launcher widgets now follow the existing Flutter cards: shared actual theme palettes and custom/system accents, Inter typography, matching purpose icons, tinted icon tiles and 14dp corners. Native panels replace Flutter-only backdrop blur.
- Each widget now has launcher configuration for device/light/dark appearance and hiding wallet information. Dashboard cards and their gallery are unchanged.
- Native selector previews match the new light/dark design. Compact widgets identify their displayed account, record, group, category or tag; tall narrow Quick actions expose additional full-width actions.

### Fixed
- Native widgets no longer crop a fixed Flutter bitmap when resized. Widget updates publish a single offline snapshot and resize callbacks select content for the space and system font size.
- Privacy mode, app lock, sign-out and wallet-loading/error states no longer expose old financial widget data. Widget snapshots are excluded from Android backup and device transfer.
- Removed invented safe-spend budgets, cash-burn defaults and best streaks. Missing exchange rates and undefined financial ratios show unavailable states; negative savings remain negative. Transfers and card payments no longer distort the native net-worth trend.
- Missing credit limits no longer imply zero limits or a misleading utilization ratio. Spending today resets the current no-spend streak without erasing its best observed run.
- Native monetary text now uses measured font and row budgets, including international glyphs and enlarged fonts, without truncating financial digits. Restored widgets without local settings default to hidden, and background updates cannot overwrite newer privacy settings.

## [1.0.33] - 2026-11-29

### Fixed
- Credit card bill payments (including imported ones) no longer count as spending or show up as Uncategorized. They still lower the paying account and reduce the card balance, like a transfer; the card purchases were already counted as expenses. History's Transfer filter now includes them.
- Editing a card bill payment showed the Expense tab as selected; it now shows a Card tab, so tapping around no longer turns it into a plain expense.

## [1.0.32] - 2026-11-28

### Changed
- The Google Play update popup now opens whenever Play has a new version. The app asks Play on every launch and return to the app, at most once every 15 minutes, instead of once per calendar day. Builds Play can never update (sideloaded) still pause checks for the day.
- On a record's details, tapping a tag, the category or an account opens History filtered to it (all dates). Use Edit to change the record.

## [1.0.31] - 2026-11-28

### Fixed
- Tapping Uncategorized in the home Categories widget showed no records. Records whose category id no longer exists (left by older imports) now count as uncategorized in History, Calendar and Workflows, matching the widget.

### Changed
- One-time repair on first launch: expense records with no category, or a category that no longer exists, move to Miscellaneous > Uncategorized. This temporary migration (lib/src/data/uncategorized_repair.dart) is marked for removal in a later release.

## [1.0.30] - 2026-11-29

### Added
- Home widgets open History with the same filters they show: period (including Last month, 2 weeks and 1 year as exact date ranges), type, category with all its subcategories, and tag.
- Top categories: tapping a category or subcategory opens History for it and the widget's time range. "(Direct)" rows match only the parent category, and Uncategorized opens uncategorized records.
- Tag breakdown chips, Savings rate income and expense tiles, Weekend vs weekday, and Unusual spending rows now link to their records.

### Fixed
- The category widget rolls sub-subcategories into their top-level subcategory, so the amount shown matches what History lists.

## [1.0.29] - 2026-11-28

### Changed

- Workflows: removed the overlapping "Tag subscriptions" and "Spot refunds" templates (same as "Auto-tag by keywords" with words filled in) and "Review captured records" (duplicated the Review inbox).

## [1.0.28] - 2026-11-30

### Added
- Workflows can be limited to several accounts and categories at once (subcategories included, or "Uncategorized"), skip chosen accounts, categories or tags, require any of a set of tags, ignore records containing chosen words, and cap the amount with a maximum.
- Workflows can remove tags, with a new "Auto-remove tags" template.
- Tapping an account in Settings › Deleted accounts opens its records in History.
- Workflows can require all keywords instead of any, and match keywords that a name or note starts with or is exactly.
- Workflows can be limited to where a record came from (by hand, SMS, notifications, statement imports, planned payments, receipt scans), to chosen weekdays, to a date window, or to foreign-currency records.
- Workflows can append a note, and a rule can stop the automations after it once it changes a record.
- Workflows can be reordered, duplicated (as a paused copy) and all run over existing records at once.
- New Workflows templates, grouped into Organize, Spot patterns and Tax & reports: Add a note, Tag subscriptions, Weekend spending, Tag a trip, Foreign currency, Spot refunds and Review captured records.

### Changed
- Archived accounts count in balances, reports and net worth according to their own "include" settings, instead of always being left out.

## [1.0.27] - 2026-11-29

### Added
- Workflows (drawer › Tools › Workflows): automations that run on every new record. Match comma-separated keywords (case-insensitive by default, optional match case and whole words) in the name or notes, filtered by record type, account and a minimum amount; then add tags, set a category, rename the payee, mark tax-deductible or reimbursable, or keep the record out of reports. Templates, a live preview and an optional one-time update of existing records are included. Rules are part of backups and cloud sync.
- Settings › Deleted accounts can delete an account permanently, together with its records, transfers and planned payments.

### Changed
- Settings merges "Feature guides" and "Explore all workflows" into one entry.
- App updates go straight to the Play Store update flow; the custom "update found" sheet is gone.
- Dashboard card corner controls (date range, currency) are 25% larger.
- History filter buttons are 30% shorter.
## [1.0.26] - 2026-11-28

### Added
- Settings › Deleted accounts lists accounts and loans deleted with history; each can be restored. Restored EMI plans stay paused.
- Loan lifecycle actions: Part payment, Pay off (prefilled foreclosure of the full outstanding amount), Close loan and Reopen loan. A loan closes automatically once paid off; a reopened paid-off loan stays open.
- Removing an account offers Archive (hidden, toggle in Settings) or Delete.
- Closed loans appear greyed out in a Closed loans section.

### Changed
- Dashboard card controls (date, currency) always stay on the title line and scale down on narrow phones.
- The Balance card no longer reserves space for the currency list when there is only one currency.
- The All accounts Manage button is 25% shorter.
- Dialog and action buttons stay side by side instead of stacking vertically.
- Deleted accounts that have history always count in totals, reports and net worth.

### Fixed
- Onboarding guide text uses theme text styles instead of raw font sizes.

## [1.0.25] - 2026-11-28

### Changed
- Dashboard corner controls are 25% smaller (text, icons and padding). Date and currency controls stay together on one line, scaling down together when necessary.
- Floating snackbars throughout the app are replaced by inline feedback that does not overlay content; error messages and Undo remain available.
- Choose color uses the selected account color with a contrasting label. The account icon opens the same color picker.
- Planned payment cards and details show title/amount, then category hierarchy/due date on one line, then schedule/account. Account names use the light accent color.
- Removed redundant day-count urgency badges while retaining the red left-edge accent.

### Fixed
- Long categories no longer push scheduled-payment metadata out of order.
- Update messages no longer promise an entirely custom/background update. Google Play's consent and installation screens remain required.

## [1.0.24] - 2026-11-27

### Changed
- Home widget currency and date-range dropdowns are taller, with larger text and icons; on compact phones the date pill moves below the title.
- Tag breakdown shows the net amount per tag (income minus expenses), signed and coloured.
- All accounts tiles are shorter, and single-currency balances sit centred in the space under the name.
- Active History filter buttons are shown in the accent colour.
- Hide from All accounts in account details is now a switch matching the other toggles.

### Fixed
- Planned payment cards no longer truncate titles while space is free, keep "Skipped" labels on one line beside their icon, and place the due-soon badge on the status line instead of an extra row.
- Loan details and loan cards showed "Paid: 0" despite posted repayments; paid now sums actual repayments.

## [1.0.23] - 2026-11-27

### Changed
- Credit utilization now opens with a total credit summary: the combined percentage used across all credit cards with a limit, a progress bar, the amount used out of the total limit and the credit still available. The per-card list underneath has even spacing.
- The Account groups widget was redesigned: each group shows its account-type icon, the number of accounts and a bar comparing its size with the largest group. The header counts all accounts and groups, and rows are evenly spaced without dividers. Savings, investment and loan accounts get their own icons.
- The account deletion screen was redesigned with a status header, a step checklist (cloud data, sign-in credentials, this device) showing waiting, in-progress, done or failed for each step, a separate privacy note and a full-width action button.

## [1.0.22] - 2026-11-27

### Added
- Google Play updates now use a custom 1Wallet update sheet with a live download progress bar (percentage and MB downloaded). After you tap Update now and confirm Google Play's one-time prompt, the update downloads in the background, then installs and restarts the app automatically, with no Later step. The sheet only appears after the app is unlocked.

### Changed
- The automatic Google Play update check runs at most once per calendar day when the app opens or returns to the foreground. Several opens on the same day, or returning after days away, trigger only one check. Failed checks retry after 3 hours, sideloaded builds stop checking for the day, and an update that already downloaded installs instead of downloading again.
- Planned payment cards show the schedule and account on one line (for example "Every 2 months on 17 from HDFC Savings", or "into" for income), spanning the card width. The plan's notes appear underneath across the full card and wrap onto more lines only when needed; notes that just repeat the plan name or were written by the app are hidden.

### Fixed
- Tapping Skip next on a planned payment more than once no longer records the same skipped occurrence twice.
- Loan repayment history no longer lists skipped EMIs or counts them as posted repayments.
- One-time planned payments read "One-time" instead of "Every 1 once".

## [1.0.21] - 2026-11-27

### Added
- Pulling down to refresh the Review inbox now also scans the last day of SMS and the active notifications from monitored apps, adding any new transactions. It runs silently, only for capture sources that are switched on and already permitted, and never brings back items that were already confirmed or dismissed.

## [1.0.20] - 2026-11-27

### Fixed
- The "Tour progress is saved on this device. Cloud sync is unavailable." message no longer pops up repeatedly. Tour progress is saved on the device first and its background cloud sync is now silent: it skips the cloud when nothing has changed (instead of a server transaction on every tour step, hint and app resume) and allows 20 seconds instead of 5 for a reconnecting network.

## [1.0.19] - 2026-11-27

### Changed
- The account editor's "Show on home" switch is now a "Hide from All accounts" tick box, which keeps the account off the All accounts home tile.
- Close account and Delete account sit side by side on one line. On narrow phones the labels shorten to Close and Delete.
- Review inbox cards are more compact with the same details: no divider, and an equal-width action row (Dismiss/Confirm/View) of full-height buttons along the bottom instead of small pills at the edges. Titles and captured text keep their full line limits.
- Button labels are always one line. When space is tight a button drops its icon first, and action rows move buttons onto a new row instead of wrapping a label (for example, Confirm no longer breaks into "Confir / m").
- The Balance tile's date range and currency controls now sit at the right edge of the tile header.
- Captured transactions in the Review inbox show the account and suggested category side by side on one line.

## [1.0.18] - 2026-11-27

### Added
- Payday countdown home widget: days until the next active salary plan (calendar-day counts, late salaries with a 7-day grace before rolling forward and flagging missed pay), pay-cycle progress, bills due before payday and what is left after them, with Record/View actions and an option to pin one of several salary plans.
- Next card bill home widget: the soonest unpaid credit-card bill with due-in/overdue/paid status, a warning when it falls before payday, and other cards' upcoming bills.
- Unusual spending home widget: categories whose month-to-date spend is well above or below their average for the same point in recent months, ignoring transfers and tiny categories and waiting for two months of history.
- The new widgets appear at the bottom of the dashboard, including for existing layouts, and can be reordered or hidden from Manage widgets.
- Browser Screen Studio with phone-sized previews and grouped live artboards of the actual Flutter screens, searchable routes, workflow shortcuts, appearance and empty-wallet controls, and disposable offline sample data.
- Rich Screen Studio sample wallet with multi-year activity, multicurrency accounts, linked planned-payment history, active and paid-off loans, populated capture review, and all supported bill-notification scenarios.

### Changed
- Custom date ranges (History, home widgets, balance period and widget manager) now open a compact calendar popup instead of a full-screen picker. Tap a start and end day, switch months or jump to a year, then Apply; a single day selects a one-day range. Days between the start and end are highlighted as one continuous band, and Clear, Cancel and Apply are equal-width buttons.
- Every app button (filled, outlined, text and elevated, including dialog actions such as Apply, Cancel and Post now) now uses the accent glass pill style of the home widget "Manage" action. Primary actions use a slightly stronger tint, and destructive actions use the same glass in the error colour.

### Fixed
- Loan repayment history and payment counts exclude paused and completed EMI plan templates instead of displaying them as additional posted repayments.
- Review & Inbox notification cards: overdue planned payments are flagged and styled as overdue with "was due" wording, alerts show their actual due date instead of "just now", titles wrap to two lines, large amounts scale down instead of truncating, card-due alerts keep the full account name and amount, action buttons are spread across the card, the unread accent spans the full card height, and transfer cards drop the redundant chip and orphaned arrow.
- Review capture and planned-payment actions now wrap to available phone width instead of isolating Confirm or Post now on a full-width row.
- Planned-payment lists, details and payment history share consistent header sizing and alignment, keeping amounts and due dates beside titles rather than moving them onto separate full-width rows. Titles stay on one line and truncate with an ellipsis.
- Planned details align the schedule status and cadence across the header and combine payment totals, next payment and accounts into one compact information panel.
- The planned summary again shows Net, Income and Expense on a single row in three separate boxes instead of wrapping onto a second line; only accessibility text sizes stack them.
- Deleted accounts no longer come back: editing a deleted loan from Past loans used to clear its deleted flag and resurface it under Accounts. Deleted loans are no longer listed, and saving an account always preserves deletion.
- Deleting an account is no longer blocked by planned payments you cannot see (EMIs of paid-off or archived loans, or plans tied to deleted accounts). The "Cannot delete account" dialog now names the blocking plans and links to Planned payments.
- Plans tied to deleted accounts are hidden from Planned payments, CSV imports never land in deleted accounts, and the web app hides deleted accounts instead of offering to unarchive them.

## [1.0.17] - 2026-11-26

### Added
- Complete rewrite of the app tour into an uninterrupted, interactive story flow guiding first-time setup across Dashboard, Logging, History, Calendar, Accounts, and Settings.
- Compact glass coach marks with illuminated neon spotlight beacons, animated pointers, and inline interactive sample previews on every core screen.
- Interactive Calendar month-end net forecasting allowing users to jump to the next month to see planned balance projections, plus one-tap day cell inspection opening sample transactions.

### Changed
- App tour is now a non-optional guided onboarding experience ensuring all users learn core capabilities before managing live finances.
- Replaced separated "basics" vs "phase 2" flows with a single cohesive narrative.

### Fixed
- Smooth anchoring and responsive card positioning for coach marks on all device viewport heights.
- Proper clean-up and navigation handling during sample day transactions sheet dismissal.

## [1.0.16] - 2026-11-26

### Added
- A skippable, resumable overlay tour introduces the dashboard, accounts, records, history, calendar and settings after first-account setup. Compact measured coach marks guide real actions; Settings offers full and individual workflow replays.
- Tour progress is isolated per account and syncs introductory steps and dismissed hints through an owner-only Firestore document for signed-in users; individual replays remain device-local.
- Optional feature guides introduce the review inbox, statement imports and planned payments without unsolicited first-visit popups.

### Changed
- New offline and signed-in wallets complete setup with at least one account before an optional tour. Existing wallets no longer receive unsolicited welcome, first-visit or resume popups.
- Replaced large tour panels with compact, measured coach marks and animated arrows. Added real-route guides and isolated interactive samples for plans, loans, forecast, credentials, account matching, inbox notifications and calendar day sheets; all workflows are replayable from Settings.
- Permission setup explains that access is optional and can be skipped without requesting device permissions.
- Raised the floating island navigation bar by 4 logical pixels on mobile.

### Fixed
- Onboarding accepts negative opening balances, explains invalid entries, protects existing wallets, and keeps drafts available if setup cannot be saved.
- Added breathing room to onboarding and dashboard cards; account forms, picker rows, and capture diagnostics adapt to large text instead of squeezing controls together. Empty account and history actions can scroll clear of the bottom navigation.
- Onboarding account colors have larger touch targets and announce their names and selection to screen readers.
- The custom color picker fits compact and landscape screens without clipping its controls and keeps edits when the viewport changes.
- Settings profile and privacy controls, appearance previews, and the planned-payment summary keep labels and amounts readable on compact screens and with larger text.
- Calendar historical balances use the correct local-day boundaries, and calendar dates and navigation actions have clearer screen-reader labels.
- Dashboard currency breakdowns retain negative balances, while dashboard summaries and transaction selectors reflow for larger text.
- Opening an add-record link with different draft parameters now opens the requested draft instead of retaining the previous one.
- Reduced-motion settings are respected during launch transitions, and permission failures provide recoverable feedback.

## [1.0.15] - 2026-11-25

### Added
- Planned details show the actual amount spent, paid, received, or transferred so far. Count-limited plans show payment progress; ongoing plans show totals without a progress bar, and date-limited plans show their end date. Existing loan payoff progress is preserved, and amounts/date/account details remain readable at enlarged text sizes.
- Offline-only mode ("Use without an account"):
  - Run 1Wallet entirely on the device with no Google sign-in, Firebase account, or cloud sync.
  - Includes an explicit consent sheet, offline status in Settings and Sync, and encrypted backup export/import shortcuts.
- "Back up & sync with Google" upgrade for offline wallets:
  - Moves the wallet to a Google account with no data loss.
  - If the account already has a cloud wallet, the user explicitly chooses to keep this device's wallet, use the cloud wallet, or merge both.
- Offline wallets can sign out from Settings or the drawer. After confirmation, this erases the device-only wallet and returns to sign-in, so you no longer need to clear app data in system settings.

### Changed
- The Clear glass finish is now the default for every component, including the island bar, menus, and toolbars. Menus keep a denser tint for legibility.

### Fixed
- Planned-payment and loan details use a compact three-line header (name; subtitle with the amount on the right; status/frequency), a tighter "…so far" summary with a visible progress track, and compact metric tiles. The payment count and end date sit flush with the summary's right edge. Loan actions pair only when their labels fit on one line.
- Summary tiles on Loans, Categories, Currencies, Cards, Imports, Data & Sync, and Data backup keep amounts whole instead of ellipsising, share equal heights, and stack at large text. Section headers, label/value rows, and card tiles no longer break words mid-way at 200% text.
- Login restores full welcome branding on standard phones and balances the action placement without hiding the footer or adding unnecessary scrolling. History uses three equal filter columns and drops the period arrows beside search (swipe the date filter to step periods); Calendar keeps category/account filters side by side. Large-text controls retain full accessible names, and Tags is disabled when no tags exist.
- The welcome screen fits normal phone viewports without scrolling and keeps its privacy footer visible. Short/large-text entry, recovery, and lock screens retain a safe overflow fallback; onboarding and setup pages no longer overscroll when their content fits.
- Loan, planned-payment, capture, and permission actions use aligned, responsive button groups instead of uneven rows.
- Review-queue actions use the same responsive grouping and stack when narrow widths would wrap their labels.
- History filters wrap into visible rows instead of clipping the horizontally scrolling filter strip; large transaction-detail amounts stay on one line.
- Loan detail's scheduled-payment button and next-EMI tile open the correct planned-payment screen.
- Planned-payment details give the name, status, and amounts room to wrap instead of squeezing or truncating them at enlarged text sizes.
- Loan repayment history uses the same full-width grouped rows and page gutters as History, rather than nesting smaller transaction cards inside another panel.
- Native home-widget previews receive explicit render dimensions so Android can generate their bitmaps without infinite-height layout errors.
- Loan, planned-payment, review, capture, feedback, import, and settings actions reflow or use clearer short labels so their text stays on one line in the tested compact layouts.
- Dashboard summaries and transaction rows reflow at larger text sizes instead of squeezing payment details and amounts together.
- Transaction entry keeps the keypad and detail fields reachable on short screens and when the keyboard is open; calculator keys retain usable touch targets.
- Onboarding, cloud-wallet recovery, glass previews, offline consent, and the unknown-route screen adapt to narrow screens and enlarged text.
- Account tiles expose their full names and selection action together to screen readers.
- Planned-payment names have more room, with amounts and due status reflowing on narrow screens.
- Forecast charts keep currency and date labels readable and distinguishable, including multiple dates in the same year. Grouped payoff markers fit their labels at larger text sizes, and zoom controls no longer cover the axis.
- Card icons remain visible when a custom account color has poor contrast with the current theme.
- The drawer privacy switch shows its full label without a redundant on/off suffix.
- Clearing or signing out of an offline wallet no longer fails on Android when an auto-backup left by a previous install cannot be deleted.
- Prevented a startup race when permissions, onboarding, or wallet ownership change before deferred setup runs.
- Prevented an Android widget-sync exception during Flutter web startup.
- Error and status messages are visible again in light and dark themes.
- Appearance settings and transaction-type controls adapt to narrow screens and larger text.
- The calendar scrolls on compact and landscape screens, and the balance header adapts to narrow widths.
- Calendar days can scroll clear of the floating add action when large navigation labels prevent docking.
- Calendar filter and dashboard headings wrap instead of truncating, and the calculator backspace has an accessible label.
- Shortened backup and recurring controls, and restored contrast to unselected glass-finish badges.
- Loan amount fields stack on narrow screens so their labels remain readable.
- Recurring amount and currency controls reflow at large text sizes.
- Opening-balance guidance wraps fully at larger text sizes.
- Currency breakdown chips grow with accessibility text instead of clipping.
- Dashboard account tiles keep account names on one line, use two-dot truncation to show more of long names, and share a uniform height; tiles grow with larger text instead of clipping, and dashboard subtitles reflow.
- The "Cloud wallet found" recovery screen now offers sign-out, and erasing or resetting the local wallet clears stale unsynced-change flags so cloud restore is no longer blocked.
- The Google sign-in label keeps comfortable button padding at larger text sizes.
- Picker rows such as onboarding currency selection are announced as separate buttons.
- Navigation tabs announce their labels once to screen readers.
- Compact action buttons provide 48 dp minimum targets without duplicating their accessible labels.
- At large text sizes, navigation keeps the selected label readable and exposes every tab to screen readers.
- The calendar menu and title are exposed as separate accessibility elements.
- The empty transaction history remains accessible in landscape.
- Tab deep links now select the requested tab and safely fall back to the first tab for invalid indexes.
- Reopening the same tab deep link selects that tab even after switching locally.
- Importing a backup created by another account now re-owns it to the importing offline wallet instead of keeping the foreign account id.
- Background SMS/notification polling now follows the active device wallet owner.

## [2.1.0] - 2026-10-26

### Added
- Comprehensive hierarchical `AGENTS.md` and architectural playbooks across all repository directories.
- Three workspace AI skills in `.agents/skills/`: `1wallet-architecture`, `1wallet-state-and-sync`, and `1wallet-test-runner`.
- Granular domain rules in `.agents/rules/` for financial math, Riverpod state, and offline synchronization.
- Architectural Decision Records (`doc/adr/`) documenting integer minor units, offline sync, and encryption.
- GitHub issue templates for bug reporting and feature requests.
- Centered empty-state components with contextual action icons across accounts, search, and transactions.

### Changed
- Improved `AppTopFadeMask` passthrough layout behavior during list scrolling.
- Hardened Firestore security rules with comprehensive emulator test coverage.

### Fixed
- Fixed empty search view clipping on narrow mobile screens.
- Prevented potential divide-by-zero errors in credit card utilization calculations when credit limit is zero.

---

## [2.0.0] - 2026-09-20

### Added
- Complete Flutter 3.x cross-platform rewrite with Material 3 styling and liquid glass widgets.
- Companion Progressive Web App (React 19 + TypeScript + Vite) in `pwa/`.
- Offline-first Cloud Firestore snapshot synchronization engine with `CloudSyncWriteGuard`.
- On-device Google ML Kit text recognition for camera and gallery receipt capture.
- Android SMS and banking notification spooler with comprehensive regex extraction engine.
- Multi-currency portfolio consolidation with historical and real-time exchange rate caching.
- Biometric hardware app lock (`local_auth`) and AES-256-GCM local encrypted backups.
