# `lib/src/ledger/` — Ledger Selectors & Derived Aggregations

## 🎯 Role & Overview
The computational engine for ledger queries. Contains pure, memoized selector functions that compute account balances, net worth, cash flow summaries, category spending, and sorted transaction lists from `LedgerState`.

---

## 📜 Key Files

- **`ledger_selectors.dart`**:
  - `accountBalance(state, account)`: Computes current balance including opening balance, income, expenses, and transfers.
  - `cashCurrencyBalancesForAccount(state, account)`: Multi-currency cash breakdown.
  - `totalBalance(state)`: Unified balance in base currency.
  - `netWorth(state)`: Returns `({Money total, Money assets, Money liabilities})`.
  - `unconvertedBalances(state, {accountId, targetCurrency, forNetWorth})`: Balances (and cash pockets) a total leaves out because no rate converts them. Every screen that shows a total must warn when this is non-empty (home uses `HomeUnconvertedBalanceWarning`), matching the PWA's `unconvertedCashPockets`.
  - `flowForPeriod(state, range)`: Returns `({Money income, Money expense})` excluding internal transfers.
  - `recordedTransactionValue(...)`: A report value in the target currency, preferring amounts recorded with the transaction (either side, `originalAmount`, stored `baseAmount`) over today's rate.
  - `planOccurrence(state, plan, ...)`, `isWithinRecurrenceEnd(occurrence, end)`: The one rule auto-post and the calendar forecast share (see invariants).
  - `sortedTransactions(state)`: Cached sorting of transactions by date descending.
  - `activeCategories(state)`, `sortedCategoriesByUsage(state)`: Category hierarchy and frequency queries.
  - `scheduledTransactions(state)`: Active scheduled recurring rules.

---

## 🛡️ Critical Invariants & Architecture

1. **Memoization via `Expando`**:
   - High-throughput selectors (like `sortedTransactions` and `scheduledTransactions`) use Dart `Expando` keyed on `LedgerState` identity to cache sorted lists and avoid repeated $O(N \log N)$ sorting during widget builds.
2. **Double-Entry Balance Formula**:
   - Expense: `sourceDelta = -amountMinor`
   - Income: `sourceDelta = +amountMinor`
   - Transfer: `sourceDelta = -sourceAmountMinor`, `counterDelta = +destinationAmountMinor`
3. **Pure Functions**:
   - Selectors must never mutate arguments or global state.
4. **Exchange Rates**:
   - A manual rate (`provider` null or blank) always beats a fetched one, in either direction; between two of the same kind the newer wins (`rateBetween`, `latestExchangeRate`).
   - With no explicit rate, a rate inferred from past transactions uses `robustRecentRate`: the newest of up to 9 recent samples within 1.5× of their median, so one mistyped transfer cannot set it.
   - `tryConvertMoney` returns `null` when the result is not finite or exceeds `kMaxSafeMinorUnits` (2^53 − 1). Totals skip `null` conversions and must surface them via `unconvertedBalances`, never silently.
5. **Reports Use Recorded Values**:
   - Past income/expense totals (`flowForPeriod`, calendar totals) use the value recorded with the transaction; only records with nothing in the target currency are converted at today's rate.
6. **Plans: One Rule for Auto-Post and Forecast**:
   - `planOccurrence` gives the amounts stored on the plan (never re-converted at today's rate); the forecast shows exactly what auto-post will post.
   - An end date includes the whole end day in local time: compare with `isWithinRecurrenceEnd`, never `isAfter` on instants.
   - A loan repayment is capped at what is still owed (`LoanPayoffTracker`, `capLoanRepayment`), so the final occurrence never overpays.
7. **Money Formatting**:
   - `formatMoney` formats from integers with the currency's minor-unit digits (IDR 2, IQD/KWD 3, JPY 0), exact up to `kMaxSafeMinorUnits`. `formatCompactMoney` stays approximate by design.

---

## 🔍 LLM / Developer Checklist

- [ ] Run `test/account_opening_balance_persistence_test.dart`, `test/ledger_persistence_test.dart` and `test/ledger_core_audit_regressions_test.dart`.
- [ ] If modifying balance formulas, verify that transfers between different currencies are converted using the recorded transfer rate rather than live market rate.
- [ ] Credit cards with a `dueDay`: an unpaid previous bill stays the current (overdue) bill until paid, even after the next cycle starts.
