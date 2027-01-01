# `lib/src/features/loans/` — Loans, Debts & Amortization

## 🎯 Role & Overview
Tracks debts and loans (money borrowed from others, money lent to others, bank mortgages/personal loans), including interest rates, tenure, EMI schedules, and payoff projections.

---

## 📜 Key Files

- **`loans_screen.dart`**: Overview of active loans, outstanding balance, monthly EMI amounts, and progress bars towards payoff.
- **`loan_forecast_simulator.dart`**: Mathematical simulator for amortizing loan schedules, simulating extra prepayments, and calculating interest savings.

---

## 🛡️ Critical Invariants & Architecture

1. **Precision in Amortization Math**:
   - Compounding interest and EMI formulas must compute payment breakdowns in integer minor units, distributing rounding residuals to the final payment installment.
2. **Directionality (Lent vs Borrowed)**:
   - Lent loans represent positive assets in net worth; borrowed loans represent liabilities. Calculations must never invert this sign convention.
3. **Loan Lifecycle** (loan detail actions):
   - **Pay EMI** posts the next scheduled instalment from the EMI plan.
   - **Part payment** records any extra repayment (prepayment); the EMI plan is unchanged, so the remaining tenure shortens.
   - **Pay off** (foreclosure) opens a repayment prefilled with the full outstanding balance (`amountMinor` query param on `/add`). Record foreclosure fees as a separate expense.
   - When a change brings the balance to exactly zero, `_applyAutoArchiveForPaidOffLoans` archives the loan and pauses its plans. It only fires on that transition, so a user who reopens a paid-off loan keeps it open. An overpaid loan (balance past zero) is never auto-archived, so its balance stays in totals and net worth.
   - Auto-posted and forecast repayments are capped at what is still owed, so the final one never overpays.
   - **Close loan / Reopen loan** archives or unarchives manually (e.g. settled or written off). Closed and paid-off loans stay on the overview under "Closed loans", greyed out.
   - Deleted loans can be restored from Settings → Deleted accounts.
4. **All-or-Nothing Save**:
   - `_saveLoan` works out every plan amount (including exchange rates) before writing. If the plan step still fails, `revertLoanSave` restores the loan account and its records, and the form shows the error under "Cannot save loan".

---

## 🔍 LLM / Developer Checklist

- [ ] Run `test/loans_screen_form_bugfix_test.dart` and `test/loans_screen_opaque_scroll_content_test.dart`.
- [ ] Verify that repayment entries correctly link to an account and deduct the EMI amount from the paying account.
