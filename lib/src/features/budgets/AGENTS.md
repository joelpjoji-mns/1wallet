# `lib/src/features/budgets/` — Monthly Budgets

## Role
- `budgets_screen.dart`: `/budgets?month=YYYY-MM` list with month navigation, on-track / near-limit (80%) / over counts and per-budget progress.
- `budget_editor_screen.dart`: `/budgets/new?category=<id>` and `/budgets/:id` create, edit and delete.

## Rules
- Maths lives in `lib/src/ledger/budget_selectors.dart`; screens only format it.
- Amounts are integer minor units in the budget currency (base currency when saved). Spending uses each record's stored base amount, split lines by their own category, and subcategories roll up to the parent.
- Calendar months in local time (`startDayOfMonth` is not used). Rollover carries `limit - spent` from the month of `createdAt` (max 120 months).
- One overall budget (no category) and one budget per category; the controller (`upsertBudget`) enforces this.
- Register new screens in `web/prototype/studio.js` and sample data in `lib/src/app/prototype_sample.dart`.
