# `lib/src/features/workflows/` — Workflows (Automations)

## 🎯 Role & Overview
Tools → Workflows in the drawer. Users build "when a record matches → then change it" automations: add tags, set a category, rename the payee, mark tax-deductible or reimbursable, or keep records out of reports.

---

## 📜 Key Files

- **`workflows_screen.dart`** (`/workflows`): Hero summary, "Your automations" list with an on/off switch per rule, and the template list.
- **`workflow_editor_screen.dart`** (`/workflows/new?template=<name>`, `/workflows/:id`): Name, "When a record" conditions (comma-separated keywords, look-in field, record type, account, minimum amount, match case, whole words), "Then" actions, live preview of records that would change, and an option to update existing records.
- **`workflow_templates.dart`**: `WorkflowTemplate` presets and the one-line rule summaries.
- Rule model and matching live in `lib/src/data/automation_rules.dart`; rules are stored in `LedgerPreferences.automationRules`, so they are part of backups and cloud sync.

---

## 🛡️ Critical Invariants

1. **New records only by default**: `LedgerController._commit` runs enabled rules only on transaction ids that were not in the previous state, and never while restoring. Editing a record never re-applies rules, so users can undo what a rule did.
2. **History changes are explicit**: Existing records change only through `saveAutomationRule(rule, applyToExisting: true)` (the "Also update existing records" switch or "Update N records now").
3. **Plans are not targets**: Scheduled, paused, skipped, void and rolled-back records are never changed (`isAutomationTarget`).
4. **Categories keep their type**: A rule's category is only set on records whose type matches the category kind; archived categories are ignored.
5. **Money in minor units**: The minimum amount is stored as base-currency minor units and compared with the absolute `baseAmount`.

---

## 🔍 LLM / Developer Checklist

- [ ] New actions or conditions: extend `AutomationRule` (fields, `copyWith`, `toJson`/`fromJson`, `hasAction`/`hasCondition`), `applyAutomationActions`, the editor and `describeAutomation*`.
- [ ] Run `flutter test test/workflow_automation_test.dart` plus the shared UI tests.
- [ ] Keep the Screen Studio entries (`/workflows`, `/workflows/new?template=tag`, `/workflows/demo-rule-travel`) and the sample rules in `prototype_sample.dart` working.
