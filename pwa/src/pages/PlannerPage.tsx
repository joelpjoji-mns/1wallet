import { useEffect, useMemo, useState } from 'react';
import { useWalletData } from '../context/WalletDataContext';
import {
  convertForDisplayWithFallback,
  EXPENSE_TYPES,
  formatMoney,
  formatTransactionAmount,
  transactionDisplayMeta,
  upcomingTransactions,
} from '../lib/ledgerSelectors';
import { normalizeLocale, recordedRates } from '../lib/money';

/**
 * There is no `budgets`/`goals` collection in the current cloud snapshot
 * schema. Rather than inventing budget/goal figures that don't exist in the
 * synced data, the planner surfaces real forward-looking data that *is*
 * synced: scheduled/paused transactions and loan payoff details already
 * present on loan accounts.
 */
export function PlannerPage() {
  const { snapshot } = useWalletData();
  const { transactions, accounts, categories, preferences, exchangeRates } = snapshot;
  const locale = normalizeLocale(preferences.locale);
  const displayCurrency = (preferences.displayCurrency || 'USD').toUpperCase();
  const baseCurrency = (preferences.baseCurrency || 'USD').toUpperCase();

  const categoryById = useMemo(() => new Map(categories.map((c) => [c.id, c] as const)), [categories]);
  const accountById = useMemo(() => new Map(accounts.map((a) => [a.id, a] as const)), [accounts]);

  // Keeps the 30-day window fresh across midnight rollovers and tab returns.
  const [nowIso, setNowIso] = useState(() => new Date().toISOString());
  useEffect(() => {
    const syncNow = () => setNowIso(new Date().toISOString());
    const timer = window.setInterval(syncNow, 60_000);
    document.addEventListener('visibilitychange', syncNow);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', syncNow);
    };
  }, []);
  const upcoming = useMemo(
    () => upcomingTransactions(transactions, nowIso, 30, accounts, exchangeRates, baseCurrency),
    [transactions, nowIso, accounts, exchangeRates, baseCurrency],
  );

  const loanAccounts = useMemo(
    () => accounts.filter((a) => a.type === 'loan' && !a.isArchived && !a.isDeleted && a.loanDetails),
    [accounts],
  );

  const { recurringUpcomingTotal, unconvertedByCurrency } = useMemo(() => {
    let total = 0;
    const unconverted = new Map<string, number>();
    const recorded = recordedRates(transactions);
    for (const t of upcoming) {
      if (t.status === 'paused') continue;
      if (!EXPENSE_TYPES.has(t.type)) continue;
      const rawAbs = Math.abs(t.amount.amountMinor);
      const baseAbs = t.baseAmount
        ? { amountMinor: Math.abs(t.baseAmount.amountMinor), currency: t.baseAmount.currency }
        : null;
      const converted = convertForDisplayWithFallback(
        { amountMinor: rawAbs, currency: t.amount.currency },
        displayCurrency,
        exchangeRates,
        baseCurrency,
        baseAbs,
        recorded,
      );
      if (converted === null) {
        const code = t.amount.currency.toUpperCase();
        unconverted.set(code, (unconverted.get(code) ?? 0) + rawAbs);
      } else {
        total += converted;
      }
    }
    return { recurringUpcomingTotal: total, unconvertedByCurrency: unconverted };
  }, [upcoming, transactions, displayCurrency, exchangeRates, baseCurrency]);

  return (
    <div className="section-panel">
      <header className="section-header">
        <div>
          <h1>Planner</h1>
          <p>Upcoming scheduled payments and loan payoffs from your real ledger.</p>
        </div>
      </header>

      <div className="glass-card" style={{ marginBottom: 20 }}>
        <h3 style={{ color: 'var(--text-muted)', fontSize: '14px', fontWeight: 600, marginBottom: '8px' }}>
          Next 30 days — scheduled outgoings
        </h3>
        <div className="stat-value" style={{ fontSize: 28 }}>
          {formatMoney({ amountMinor: recurringUpcomingTotal, currency: displayCurrency }, locale)}
        </div>
        {unconvertedByCurrency.size > 0 && (
          <p style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 8 }}>
            Additional (no FX rate to {displayCurrency}):{' '}
            {[...unconvertedByCurrency.entries()]
              .map(([currency, amountMinor]) => formatMoney({ amountMinor, currency }, locale))
              .join(', ')}
          </p>
        )}
      </div>

      <div className="glass-card" style={{ marginBottom: 20 }}>
        <h3 style={{ marginBottom: 12 }}>Upcoming scheduled transactions</h3>
        {upcoming.length === 0 ? (
          <p style={{ color: 'var(--text-muted)' }}>No scheduled transactions in the next 30 days.</p>
        ) : (
          upcoming.map((t) => {
            const meta = transactionDisplayMeta(t);
            return (
              <div key={t.id} className="transaction-row">
                <div>
                  <div style={{ fontWeight: 600 }}>
                    {t.name || categoryById.get(t.categoryId ?? '')?.name || t.type}
                    {t.status === 'paused' ? ' (paused)' : ''}
                  </div>
                  <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                    {accountById.get(t.accountId)?.name ?? 'Unknown'} ·{' '}
                    {new Date(t.occurredAt).toLocaleDateString(locale)}
                    {t.recurrenceFrequency ? ` · repeats ${t.recurrenceFrequency}` : ''}
                  </div>
                </div>
                <div style={{ fontWeight: 600, color: meta.color }}>
                  {formatTransactionAmount(t, locale)}
                </div>
              </div>
            );
          })
        )}
      </div>

      <div className="glass-card">
        <h3 style={{ marginBottom: 12 }}>Loan payoff plans</h3>
        {loanAccounts.length === 0 ? (
          <p style={{ color: 'var(--text-muted)' }}>No loan accounts synced.</p>
        ) : (
          loanAccounts.map((a) => {
            const details = a.loanDetails;
            return (
              <div key={a.id} className="transaction-row">
                <div>
                  <div style={{ fontWeight: 600 }}>{a.name}</div>
                  <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                    {details?.repaymentCount ? `${details.repaymentCount} payments` : 'Ongoing'}
                    {details?.recurrenceFrequency ? ` · ${details.recurrenceFrequency}` : ''}
                  </div>
                </div>
                <div style={{ fontWeight: 600 }}>
                  {details?.repaymentAmount ? formatMoney(details.repaymentAmount, locale) : '—'}
                </div>
              </div>
            );
          })
        )}
      </div>
    </div>
  );
}
