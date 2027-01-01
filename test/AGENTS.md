# `test/` — Flutter Test Suite & Quality Assurance

## 🎯 Role & Overview
Contains unit tests, widget tests, BDD executable specifications, accessibility verifications, integration flows, and test fixtures for the 1Wallet Flutter application. Guards financial balance math, state persistence, cloud write guards, and navigation against regressions.

---

## 🏛️ The 1Wallet Testing Pyramid

The testing strategy follows a 5-tier pyramid designed for rapid feedback and rigorous invariant verification:

| Layer | Purpose | Tooling / Files | Execution Command |
| :--- | :--- | :--- | :--- |
| **Tier 1: Unit & Domain** | Integer money arithmetic, ledger serialization, codecs, SMS parsers | `test/ledger_*_test.dart`, `test/sms_parser_test.dart` | `flutter test test/ledger_serialization_test.dart` |
| **Tier 2: Widget & UI Matrix** | Route rendering, responsive design, dark/light themes, design system guard | `test/ui_route_matrix_test.dart`, `test/ui_design_system_guard_test.dart` | `flutter test test/ui_route_matrix_test.dart` |
| **Tier 3: BDD / Executable Specs** | Business-readable `.feature` files for offline & money invariants | `test/bdd/features/*.feature`, `test/bdd_suite_test.dart` | `flutter test test/bdd_suite_test.dart` |
| **Tier 4: Accessibility (a11y)** | WCAG 2.1 AA tap-target and labeled-target guidelines, text scale, RTL | `test/accessibility/*_test.dart` | `flutter test test/accessibility/` |
| **Tier 5: Integration / E2E & Perf** | End-to-end user flows, timeline tracing, jank detection, startup budgets | `integration_test/` | `flutter drive --no-dds --keep-app-running -d <disposable-device> --driver test_driver/integration_test.dart --target integration_test/perf_timeline_test.dart` |

Use only a disposable device for integration tests: Flutter may install or
uninstall the app and delete its local data. Always specify the device explicitly.
`flutter test` defaults to uninstalling unless `--no-uninstall` is passed;
`flutter drive` defaults to uninstalling unless `--keep-app-running` is passed.
The PR workflows run the `test/` suites, not the device tests in `integration_test/`.
On a clean Android build, Flutter 3.47 may not recognize the launcher
`activity-alias` in the source manifest. If it reports no launch activity,
generate plugin registration with `flutter pub get` and use
`flutter drive --use-application-binary` with a debug APK built for the test
entry point. Do not change the production manifest to work around discovery.

### Visual verification (required for UI changes)

Automated tests are necessary but not sufficient for UI work. Every UI change
must also be checked visually in **Screen Studio**, the real Flutter app
rendered in the browser at phone sizes with sample data:

```powershell
.\scripts\build-prototype.ps1      # rebuild after the final edit
node scripts\serve-prototype.mjs   # http://127.0.0.1:4173 (reuse if already running)
```

Check each touched screen, and the screens that share a changed widget, at
390, 360 and 320 widths, in AMOLED and Light, with the sample and empty
wallets. Scroll through each screen, open its dialogs and sheets, and tap
through the flow. When the visual pass finds a bug, add a widget test that
reproduces it before fixing it. The full checklist and automation tips are in
`web/prototype/README.md`.

---

## 🏗️ Organization & Key Helpers

- **`flutter_test_config.dart`**: Test runner configuration and test environment setup. Golden images are compared on Windows only, where the baselines are rendered; the `golden-images` job in `pr-validation.yml` runs them. Add each new file that uses `matchesGoldenFile` to that job (`scripts/ci-coverage.test.mjs` checks this).
- **`test_harness.dart`**: Boilerplate test harness providing mocked Riverpod containers, Fake authentication users, and standard screen test wrappers.
- **`test_prefs.dart` & `test_sp.dart`**: In-memory `SharedPreferences` mocks for deterministic testing without disk I/O.
- **`fixtures/`**: Sample bank SMS messages, mock PDF statements, and sample CSV export files.
- **`offline_mode_fakes.dart`**: `FakeAuthRepository` (scripted Google sign-in, no Firebase), `MemoryLedgerRepository` and `FakeUpgradeGateway` (Firestore stand-in for the offline → Google upgrade).
- **`bdd/`**: Behavior-driven development suite containing `.feature` files, Gherkin parsers, step definitions, and report generators.

### Offline mode coverage

| Test | Covers |
| :--- | :--- |
| `offline_mode_startup_test.dart` | Offline startup routing with no Firebase. Default online flow unchanged. Foreign/interrupted ownership. Cloud sync stays disabled and never reaches Firestore. |
| `offline_backup_roundtrip_test.dart` | Encrypted export → wipe → import, local-owner re-ownership, wrong/missing passphrases, truncated and tampered envelopes preserving both in-memory and durable wallet state, legacy archive confirmation, and rejection of empty export passphrases. |
| `data_backup_save_status_test.dart` | The Data backup screen never reports an archive or auto-backup as saved unless the file was actually written. |
| `offline_upgrade_migration_test.dart` | Offline → Google migration: no cloud wallet, and keep local / keep cloud / merge / cancel / failure branches. Also `mergeLedgerStates`. |
| `owner_claim_rekey_test.dart` | Every path that gives a device wallet a new owner re-keys its secure account fields (interrupted upgrade, signed-in preload, commit, legacy unowned wallets). A source guard requires `rekeyLedgerForOwner` for owner changes. |
| `scheduled_reminder_privacy_test.dart` | Scheduled payment reminders leave out the label and amount when app lock or privacy mode is on. The native capture-alert counterpart is `CaptureQueueTest.captureAlertsHideAmountAndCardDigitsWhenAppLockOrPrivacyIsOn`. |
| `login_offline_option_test.dart` | Offline entry button and acknowledgement gate. |
| `offline_mode_screens_test.dart` | Settings and Sync render the offline state through the real router. |
| `bdd_suite_test.dart` | Executable business specs verifying offline balance deductions and cloud sync write guard isolation. |
| `bdd/features/ledger_persistence_recovery.feature` | The real controller and repository reject failed preference writes without losing the prior wallet, then persist one expense on retry. Uses a temporary mirror and reloads preferences before opening a fresh controller. |

### Known issues are tests too

A confirmed bug that is not fixed yet gets a test wrapped in `knownIssue(reason, body)` from `known_issue.dart` (the PWA, Functions and scripts suites have their own copy). The body describes the **correct** behaviour. It passes while the bug exists and **fails as soon as the bug is fixed**; then remove the wrapper and keep the test. Never use it for a test you do not understand, and never use `skip`.

### Money, storage and sync safety net

| Test | Covers |
| :--- | :--- |
| `ledger_math_contract_test.dart` | Reads `fixtures/ledger_math_contract.json`: balances, transfers, conversion and rounding that Flutter, the PWA and MCP must agree on. Change the fixture only together with all three. |
| `ledger_properties_test.dart` | Seeded random edits, transfers, deletes, restores, imports and schedules. A failure prints the seed. |
| `wallet_storage_fault_matrix_test.dart` | Refuses or throws on every single preference write of each operation, restarts, and checks the wallet is either the old or the new one. |
| `cloud_sync_end_to_end_test.dart` | The real sync controller, ledger and storage against `fake_firestore.dart`. `sync_device.dart` gives you phones that share a cloud, restart, and go offline. The fake does not evaluate security rules; `firebase/rules.test.mjs` does. |
| `bdd/features/wallet_journeys.feature` | Offline use, Google upgrade, cancel, sign-out, account switch and retry on the same real stack. |
| `auth_controller_test.dart`, `exchange_rate_service_test.dart` | Sign-in, sign-out and session loss; rate downloads that fail or arrive after the wallet changed. |
| `app_router_contract_test.dart` | No link shows wallet data before startup, sign-in or a foreign-owner check allows it. |
| `secure_account_details_screen_test.dart` | Identity check, encryption and failed saves of card and bank details. |
| `capture_spool_drain_test.dart`, `capture_parity_corpus_test.dart` | Native alert hand-over, and one corpus that Kotlin reads too. |

### Cross-client and release contracts

- `fixtures/wallet_codec_contract.json` is a synthetic wallet shared by the Flutter, PWA and Firebase Functions MCP suites. It covers distinct currencies for both transfer legs, a local booking date, a UTC instant, and an amount at JavaScript's safe integer ceiling. Preserve extension data and ciphertext on the PWA/MCP wire; Dart's typed codec is tested for its known fields.
- Run `node --test scripts/*.test.mjs` for the offline workflow and release checks. The release-note CLI tests generate Play and Fastlane output only in temporary directories.

### Design-system & a11y coverage

| Test | Covers |
| :--- | :--- |
| `ui_route_matrix_test.dart` | Renders inventoried populated, empty-wallet, and gated routes across selected phone, landscape, tablet, theme, and text-scale variants. Scrolls available vertical viewports and checks rendered button labels; also samples dialogs, a keyboard, and offline consent. It filters the known `semantics.parentDataDirty` harness error and is not exhaustive interaction coverage. |
| `ui_design_system_guard_test.dart` | Lint-style guard: feature screens may not use raw radii, font sizes or families, hex/named colours, inline `SnackBar`s or `MaterialBanner`s, raw bottom sheets, Material `Card`/`ListTile`/`Switch`/`AppBar`, or extra `Scaffold`s. |
| `app_kit_helpers_test.dart` | Canonical helpers: `showAppConfirmDialog`, `showAppSheet`, `AppLoadingState`, `EmptyState`, `AppGroupedSection`/`AppGroupedTile`. |
| `prototype_runtime_test.dart` | Screen Studio safety and coverage: prototype keys stay in memory, sample references resolve, the demo inbox covers every alert type, and gated UI opens without changing production startup. |
| `accessibility/a11y_guidelines_test.dart` | Sweeps main routes with `androidTapTargetGuideline` and `labeledTapTargetGuideline` (known violations are an explicit, commented allowlist; remove entries as they are fixed), plus 2.0x text-scale and RTL header checks. Contrast is checked separately in `contrast_test.dart`. |
| `accessibility/contrast_test.dart` | WCAG 4.5:1 for the theme colour pairs over every accent, intensity and elevation, and for rendered text on pages with opaque cards. The three main tabs are left out because glass and charts make the sampled background unreliable. |
| `theme_optics_settings_test.dart` | Every appearance setting survives a restart, is clamped, goes back when a write is refused, and reaches the running app. Sliders follow the finger and save once. |
| `shared_components_golden_test.dart` | Four pictures of settings rows, the empty state and the confirmation dialog. Look at the old and new image before you run it with `--update-goldens`. |
| `app_lock_preferences_test.dart` | Checks protected semantics and input before unlock and when becoming inactive at 320/360/390 logical pixels. The 320px AMOLED/200% and 390px Light/100% goldens use a fixed viewport and DPR and load Inter and Material Icons. Review both image diffs before accepting an intentional layout change; regenerate with `flutter test --update-goldens test/app_lock_preferences_test.dart` only after that review. |

---

## 🥒 BDD & Executable Specifications

BDD scenarios reside in `test/bdd/features/` and are authored in business-readable Gherkin language:
```gherkin
Feature: Offline Wallet Transaction Management
  Scenario: Add expense in offline mode updates balance and triggers no cloud writes
    Given an offline wallet with 1000 minor units
    When I add a 250 expense for "Groceries"
    Then balance shows 750 minor units
    And no cloud write occurs
```

### Running BDD Specs and Generating Reports
```bash
# Execute the BDD suite
flutter test test/bdd_suite_test.dart

# View generated reports:
# - build/reports/bdd_summary.txt (Human-readable summary)
# - build/reports/bdd_report.json (Standard Cucumber/Gherkin JSON for CI artifact ingestion)
```

---

## 🛡️ Critical Invariants & Architecture

1. **Auto-Backup Disabling in Tests**:
   - Tests that initialize `LedgerController` must set `LedgerProvidersConfig.disableAutoBackup = true` to prevent periodic backup timers or file system writes from persisting across test cases.
2. **Deterministic Time**:
   - Tests involving recurring rules, relative timestamps, or calendar days should use explicit fixed `DateTime` instances rather than `DateTime.now()`.
3. **Integer Minor Units Invariant**:
   - Tests must assert exact integer amounts (`Money.amountMinor`). Never perform assertions with floating point numbers (`double`).
4. **Offline Isolation Invariant**:
   - Any test marked offline must verify `cloudWritesAllowed(...) == false` and assert zero calls to Firestore.
5. **Repo-Wide Regression Test Invariant (Mandatory on Every Bug Fix)**:
   - Every bug report or defect fix MUST add a regression or BDD test that reproduces the exact issue and, whenever the bug pattern can repeat (e.g. `GlassAppBar` surface defaults, nested `ListView` in `RouteScaffold`, duplicate keys in `GlassGroupedSection`, read-only token scope guards, lockfile/runtime constraints), asserts the invariant across **all matching usages in the app/repo**, not just the single file where it was noticed.

---

## 🧪 Running Tests Locally & in Container

### Local Execution
```bash
# Run the entire Flutter test suite
flutter test

# Run with test coverage
flutter test --coverage

# Run only the BDD executable specifications
flutter test test/bdd_suite_test.dart

# Run a specific unit test file
flutter test test/ledger_persistence_test.dart

# Run tests matching a specific pattern
flutter test --name "opening balance"
```

### Containerized Execution (Docker / Devcontainer)
```bash
# Run tests inside the pinned Linux devcontainer
docker run --rm -v "$(pwd)":/workspace -w /workspace ghcr.io/cirruslabs/flutter:3.47.7 \
  flutter test test/bdd_suite_test.dart

# Run full CI suite with coverage gate inside container
docker run --rm -v "$(pwd)":/workspace -w /workspace ghcr.io/cirruslabs/flutter:3.47.7 \
  bash -c "flutter pub get && flutter test --coverage"
```
