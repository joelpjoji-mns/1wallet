# `lib/src/features/accounts/` — Accounts Management

## 🎯 Role & Overview
Handles display, creation, editing, and secure balance details for user financial accounts (Checking, Savings, Cash, Credit Card, Investment).

---

## 📜 Key Files

- **`accounts_screen.dart`**: Primary list view of accounts grouped by type, showing balances, currency tags, and net worth contribution.
- **`account_editor_screen.dart`**: Form for creating or updating accounts (name, type, currency, opening balance, color, icon, credit limit).
- **`secure_account_details_screen.dart`**: Protected view for sensitive account details, credit limits, account numbers/identifiers, and encryption states.
- **`secure_details_access.dart`**: The unlock shared by the card and Secure details, and the decryption of an account's secure fields.

---

## 🛡️ Critical Invariants & Architecture

1. **Opening Balance Handling**:
   - An account's opening balance must be reflected in net balance calculations without double-counting when adjustments or opening balance transactions exist.
2. **Account Deletion Safety**:
   - Deleting an account must warn the user if transactions are associated with it, offering deletion options (cascade delete vs reassigning).
3. **Multi-Currency Accounts**:
   - Each account has an immutable base currency. If transactions in foreign currencies are posted to it, conversion is handled through ledger selectors.
4. **One Unlock per Account Visit**:
   - Ask for identity only through `secureDetailsUnlockProvider`. The unlock is held in memory for one user and one account, and ends when the card is hidden, the account page closes or the app is hidden. Wipe decrypted values when it ends, including custom fields.
   - Secure details shows its form only after the stored values are loaded, so Save cannot write blanks over them.
5. **Reconciliation and Patch Edits**:
   - Reconciliation appends a dated adjustment and stores the reconciled balance/time. Account edits preserve unrelated fields rather than replacing them with form defaults.
6. **Secure Details Deletion**:
   - Clearing every secure field deletes the encrypted payload. Replacing unreadable restored data requires an explicit action; failed saves remain visible and must not navigate away as though successful.

---

## 🔍 LLM / Developer Checklist

- [ ] When modifying account editor forms, ensure integer minor unit conversions for opening balance and credit limits.
- [ ] Check `test/account_delete_flow_test.dart` and `test/account_opening_balance_persistence_test.dart` after modifications.
- [ ] Run `test/secure_account_details_screen_test.dart` after changing the card, the unlock or Secure details.
