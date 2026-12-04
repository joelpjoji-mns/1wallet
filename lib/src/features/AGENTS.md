# `lib/src/features/` — Application Features Overview

## 🎯 Role & Overview
The `features/` directory contains screen-level UI and user workflows for 1Wallet. Each feature represents a cohesive functional domain organized into its own dedicated subdirectory.

---

## 🗂️ Feature Modules Catalog

| Directory | Domain Description | Detailed Guide |
| :--- | :--- | :--- |
| `accounts/` | Account list, creation, editing, and secure details | [accounts/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/accounts/AGENTS.md) |
| `calendar/` | Monthly financial calendar & daily forecast projection | [calendar/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/calendar/AGENTS.md) |
| `capture/` | Receipt OCR scanning, review queue, SMS reader & diagnostics | [capture/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/capture/AGENTS.md) |
| `cards/` | Credit/debit card visualization and payment planning | [cards/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/cards/AGENTS.md) |
| `categories/` | Category hierarchy tree, budget allocations & icon picker | [categories/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/categories/AGENTS.md) |
| `common/` | Shared scaffolds, pickers, and reusable feature widgets | [common/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/common/AGENTS.md) |
| `currencies/` | Multi-currency FX management & primary currency selector | [currencies/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/currencies/AGENTS.md) |
| `home/` | Main dashboard, modular widget cards, summary metrics | [home/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/home/AGENTS.md) |
| `imports/` | Bank statement import screens (PDF, CSV) | [imports/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/imports/AGENTS.md) |
| `launch/` | Brand splash screen and initialization sequence | [launch/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/launch/AGENTS.md) |
| `loans/` | Loan management, debt amortization & payoff simulation | [loans/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/loans/AGENTS.md) |
| `login/` | Google sign-in and offline-only ("Local Wallet") mode entry | [login/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/login/AGENTS.md) |
| `main/` | Main shell, navigation bar, side drawer & navigation rail | [main/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/main/AGENTS.md) |
| `notifications/` | Local notifications manager and budget alerts | [notifications/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/notifications/AGENTS.md) |
| `onboarding/` | First-run setup wizard and default wallet creation | [onboarding/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/onboarding/AGENTS.md) |
| `recurring/` | Recurring payment rules, subscriptions & scheduled bills | [recurring/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/recurring/AGENTS.md) |
| `routes/` | Route definitions and screen factories for GoRouter | [routes/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/routes/AGENTS.md) |
| `settings/` | User preferences, data backup/restore, permission setup, offline mode card & Google upgrade flow | [settings/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/settings/AGENTS.md) |
| `sync/` | Cloud sync status, manual sync triggers & conflict screen | [sync/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/sync/AGENTS.md) |
| `transactions/` | Transaction listing, creation calculator & detail editor | [transactions/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/transactions/AGENTS.md) |
| `updates/` | Release history provider and CI release metadata | [updates/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/updates/AGENTS.md) |
| `workflows/` | Workflows automations: keyword rules that tag, categorize, rename or flag records | [workflows/AGENTS.md](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/features/workflows/AGENTS.md) |

---

## 🛡️ Critical Feature Architecture Conventions

1. **Riverpod Consumption**:
   - Use `ConsumerWidget` or `ConsumerStatefulWidget`. Read values using `ref.watch(provider)` for reactive UI, or `ref.read(provider)` in callbacks.
2. **Selectors Over Raw Loops**:
   - Never compute balances or filter transaction lists manually in widget `build()` methods. Always utilize selectors from `lib/src/ledger/ledger_selectors.dart` to maximize caching and minimize unnecessary rebuilds.
3. **Responsive & Adaptive Shell**:
   - Screen layouts must adapt to both portrait mobile phones and wide desktop/tablet screens.
4. **One design system** (see `lib/src/widgets/AGENTS.md` and `lib/src/design/AGENTS.md`):
   - Pushed routes use `RouteScaffold`; MainShell tabs use `AppScreen`. Only MainShell and the launch/login/onboarding brand screens own a `Scaffold`.
   - Compose `app_kit.dart` primitives (SectionCard, AppPanel, AppGroupedSection/Tile, PremiumRow, AppSwitchListTile, EmptyState, AppLoadingState, showAppConfirmDialog, showAppSheet, AppButtonStyles) instead of Material `Card`/`ListTile`/`Switch`, inline `SnackBar`s, `MaterialBanner`s or raw `showModalBottomSheet`.
   - No raw `fontSize`, `BorderRadius.circular(<n>)`, numeric `EdgeInsets`, `Colors.<hue>` or hex colours in feature screens: use `textTheme` roles, `AppRadii`, `AppSpacing`, `ColorScheme` roles (`scheme.positive`/`scheme.warning`/`tone.resolve(scheme)`).
   - Enforced by `test/ui_design_system_guard_test.dart`; layouts are checked at 360 dp, 1.3× text, tablet, light/AMOLED and with an empty wallet by `test/ui_route_matrix_test.dart`. The inventory and canonical-choice table live in `doc/ui-audit.md`.
5. **Visual verification in Screen Studio**:
   - Before the work is done, check every screen change in Screen Studio (`.\scripts\build-prototype.ps1`, `node scripts\serve-prototype.mjs`) at 390, 360 and 320 widths, in AMOLED and Light, with the sample and empty wallets. See `web/prototype/README.md`.
   - Add every new route to the `screens` list in `web/prototype/studio.js`. A new scenario needs fictitious sample data in `lib/src/app/prototype_sample.dart` so the screen shows realistic and edge-case content.
