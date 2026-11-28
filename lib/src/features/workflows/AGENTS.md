# `lib/src/features/workflows/` — Workflows (Automations)

## 🎯 Role & Overview
Tools → Workflows in the drawer. Users build "when a record matches → then change it" automations: add or remove tags, set a category, rename the payee, append a note, mark tax-deductible or reimbursable, or keep records out of reports.

---

## 📜 Key Files

- **`workflows_screen.dart`** (`/workflows`): Hero summary, "Your automations" list with an on/off switch per rule, Reorder (drag sheet that sets run order) and Run all now, and templates grouped into Organize / Spot patterns / Tax & reports.
- **`workflow_editor_screen.dart`** (`/workflows/new?template=<name>`, `/workflows/:id`): Name, "When a record" (comma-separated keywords and "but not containing" words, look-in field, record type, any/all words, contains / starts with / is exactly, match case, whole words), "Only if" scopes (multi-select accounts / categories / tags, each with a "Skip" list, sources, a date window, weekdays, foreign currency only, plus min and max amount), "Then" actions (add tags, remove tags, category, rename, append note, flags), live preview, "Stop other automations", an option to update existing records, and Duplicate in the header.
- **`workflow_templates.dart`**: `WorkflowTemplate` presets and the one-line rule summaries.
- Rule model and matching live in `lib/src/data/automation_rules.dart`; rules are stored in `LedgerPreferences.automationRules`, so they are part of backups and cloud sync.

---

## 🛡️ Critical Invariants

1. **New records only by default**: `LedgerController._commit` runs enabled rules only on transaction ids that were not in the previous state, and never while restoring. Editing a record never re-applies rules, so users can undo what a rule did.
2. **History changes are explicit**: Existing records change only through `saveAutomationRule(rule, applyToExisting: true)` (the "Also update existing records" switch or "Update N records now").
3. **Plans are not targets**: Scheduled, paused, skipped, void and rolled-back records are never changed (`isAutomationTarget`).
4. **Categories keep their type**: A rule's category is only set on records whose type matches the category kind; archived categories are ignored.
5. **Money in minor units**: Min and max amounts are stored as base-currency minor units and compared with the absolute `baseAmount`.
6. **Scope semantics**: Every set condition must hold. Include lists match on any entry; skip lists reject on any entry. Accounts match the source or counter account; categories include all subcategory levels (`kAutomationUncategorized` matches records without a category); tags compare case-insensitively.
7. **Tag order**: `removeTags` runs before `addTags`, so one rule can swap a tag. Legacy rules with a single `accountId` load into `accountIds`.
8. **Run order**: Rules run in list order. A rule with `stopProcessing` stops later rules only when it actually changed the record. `reorderAutomationRules`, `duplicateAutomationRule` (paused copy after the original) and `runAutomationsOnExisting` live on `LedgerController`.
9. **Dates and sources**: Weekday and date-window checks use the record's local calendar day; `activeFrom`/`activeUntil` are inclusive and stored as `yyyy-MM-dd`. Sources group raw `TransactionRecord.source` values via `AutomationSource.of` (unknown values count as "Added by hand"). Excluded keywords always use a plain contains check, whatever the match style. `appendNote` is skipped when the notes already contain it.

---

## 🔍 LLM / Developer Checklist

- [ ] New actions or conditions: extend `AutomationRule` (fields, `copyWith`, `toJson`/`fromJson`, `hasAction`/`hasCondition`), `applyAutomationActions`, the editor and `describeAutomation*`.
- [ ] Run `flutter test test/workflow_automation_test.dart` plus the shared UI tests.
- [ ] Keep the Screen Studio entries (`/workflows`, `/workflows/new?template=tag`, `/workflows/demo-rule-travel`) and the sample rules in `prototype_sample.dart` working.
