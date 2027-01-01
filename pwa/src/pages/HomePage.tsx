import { useEffect, useMemo, useState } from 'react';
import { Receipt, RefreshCw } from 'lucide-react';
import { useWalletData } from '../context/WalletDataContext';
import { normalizeLocale, recordedRates } from '../lib/money';
import {
  accountBalance,
  accountBalanceMap,
  accountTypeLabel,
  categoryAmounts,
  convertForDisplayWithFallback,
  EXPENSE_TYPES,
  formatMoney,
  formatTransactionAmount,
  INACTIVE_STATUSES,
  INCOME_TYPES,
  rootCategoryFor,
  shouldIncludeAccountInTotals,
  sortedTransactions,
  transactionDisplayMeta,
  unconvertedCashPockets,
} from '../lib/ledgerSelectors';

function formatLastSynced(iso: string | null): string {
  if (!iso) return 'Never synced';
  const ms = Date.parse(iso);
  if (Number.isNaN(ms)) return 'Never synced';
  return new Date(ms).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' });
}

/** Real home dashboard: totals and recents are computed only from synced data. */
export function HomePage() {
  const {
    snapshot,
    phase,
    error,
    lastSyncedAt,
    isOnline,
    isStale,
    hasUnsyncedChanges,
    refresh,
  } = useWalletData();
  const { accounts, transactions, categories, preferences, exchangeRates } = snapshot;
  const displayCurrency = (preferences.displayCurrency || 'USD').toUpperCase();
  const baseCurrency = (preferences.baseCurrency || 'USD').toUpperCase();
  const locale = preferences.locale || 'en-US';

  const balances = useMemo(
    () => accountBalanceMap(accounts, transactions, exchangeRates, baseCurrency),
    [accounts, transactions, exchangeRates, baseCurrency],
  );

  const recorded = useMemo(() => recordedRates(transactions), [transactions]);

  const activeAccounts = useMemo(
    () => accounts.filter((a) => shouldIncludeAccountInTotals(a)),
    [accounts],
  );

  const totalsByCurrency = useMemo(() => {
    const totals = new Map<string, number>();
    for (const account of activeAccounts) {
      const balance = accountBalance(balances, account);
      const code = balance.currency.toUpperCase();
      totals.set(code, (totals.get(code) ?? 0) + balance.amountMinor);
      for (const pocket of unconvertedCashPockets(account, transactions, exchangeRates, baseCurrency)) {
        const pCode = pocket.currency.toUpperCase();
        totals.set(pCode, (totals.get(pCode) ?? 0) + pocket.amountMinor);
      }
    }
    return totals;
  }, [activeAccounts, balances, transactions, exchangeRates, baseCurrency]);

  const recent = useMemo(
    () => sortedTransactions(transactions, { includeScheduled: false }).slice(0, 6),
    [transactions],
  );

  // Keeps the month boundary current across midnight/month rollovers and tab returns.
  const [monthStart, setMonthStart] = useState(() => {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), 1).getTime();
  });
  useEffect(() => {
    const syncMonth = () => {
      const now = new Date();
      const next = new Date(now.getFullYear(), now.getMonth(), 1).getTime();
      setMonthStart((prev) => (prev === next ? prev : next));
    };
    const timer = window.setInterval(syncMonth, 60_000);
    document.addEventListener('visibilitychange', syncMonth);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', syncMonth);
    };
  }, []);
  const categoryById = useMemo(() => new Map(categories.map((c) => [c.id, c] as const)), [categories]);

  const { topCategories, unconvertedSpendByCurrency, monthIncomeMinor, monthExpenseMinor, invalidSplits } = useMemo(() => {
    const netTotals = new Map<string, number>();
    const unconverted = new Map<string, number>();
    let incomeTotal = 0;
    let expenseTotal = 0;
    let invalidSplits = false;
    for (const t of transactions) {
      const isIncome = INCOME_TYPES.has(t.type);
      const isExpense = EXPENSE_TYPES.has(t.type);
      if (!isIncome && !isExpense) continue;
      if (INACTIVE_STATUSES.has(t.status) || t.isExcludedFromReports) continue;
      const time = Date.parse(t.occurredAt);
      if (Number.isNaN(time) || time < monthStart) continue;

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
        continue;
      }
      if (isIncome) {
        incomeTotal += converted;
      } else {
        expenseTotal += converted;
      }
      const signed = isIncome ? converted : -converted;
      const lines = categoryAmounts(t, signed);
      if (lines === null) {
        invalidSplits = true;
        continue;
      }
      for (const line of lines) {
        const category = line.categoryId ? categoryById.get(line.categoryId) : undefined;
        const rootId = category ? rootCategoryFor(category, categoryById).id : '__uncategorized__';
        netTotals.set(rootId, (netTotals.get(rootId) ?? 0) + line.amountMinor);
      }
    }
    const items = [...netTotals.entries()]
      .filter(([, amountMinor]) => amountMinor !== 0)
      .sort((a, b) => Math.abs(b[1]) - Math.abs(a[1]))
      .slice(0, 6)
      .map(([categoryId, amountMinor]) => ({
        categoryId,
        category: categoryId === '__uncategorized__' ? undefined : categoryById.get(categoryId),
        amountMinor,
      }));
    return {
      topCategories: items,
      unconvertedSpendByCurrency: unconverted,
      monthIncomeMinor: incomeTotal,
      monthExpenseMinor: expenseTotal,
      invalidSplits,
    };
  }, [transactions, monthStart, categoryById, displayCurrency, exchangeRates, baseCurrency, recorded]);

  const accountGroups = useMemo(() => {
    const groups = new Map<string, { label: string; amountMinor: number; count: number }>();
    for (const account of accounts) {
      if (account.isArchived || account.isDeleted) continue;
      const label = accountTypeLabel(account.type);
      const balance = accountBalance(balances, account);
      const converted = convertForDisplayWithFallback(balance, displayCurrency, exchangeRates, baseCurrency, null, recorded);
      if (converted === null) continue;
      const existing = groups.get(label) ?? { label, amountMinor: 0, count: 0 };
      existing.amountMinor += converted;
      existing.count += 1;
      groups.set(label, existing);
    }
    return [...groups.values()]
      .sort((a, b) => {
        const cmp = Math.abs(b.amountMinor) - Math.abs(a.amountMinor);
        return cmp === 0 ? a.label.localeCompare(b.label) : cmp;
      })
      .slice(0, 6);
  }, [accounts, balances, displayCurrency, exchangeRates, baseCurrency, recorded]);

  const maxCategoryAbs = topCategories[0] ? Math.abs(topCategories[0].amountMinor) : 1;
  const maxGroupAbs = accountGroups[0] ? Math.abs(accountGroups[0].amountMinor) : 1;
  const netSavedMinor = monthIncomeMinor - monthExpenseMinor;
  const savingsPct =
    monthIncomeMinor > 0
      ? Math.max(-999, Math.min(100, Math.round((netSavedMinor / monthIncomeMinor) * 100)))
      : null;
  const isWorking = phase === 'loading' || phase === 'saving';
  const isFailed = phase === 'error' || phase === 'conflict' || !isOnline;
  const syncLabel = isWorking
    ? 'Syncing…'
    : isFailed
      ? 'Sync failed'
      : hasUnsyncedChanges
        ? 'Unsynced'
        : 'Synced';

  return (
    <div style={{ maxWidth: '1400px', margin: '0 auto' }}>
      <header style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '32px', gap: 16, flexWrap: 'wrap' }}>
        <div>
          <h1 style={{ fontSize: '28px', fontWeight: 800 }}>Overview</h1>
          <p style={{ color: 'var(--text-muted)' }}>
            {accounts.length === 0
              ? 'No wallet data synced yet — add an account to get started.'
              : "Here's your real, synced financial summary."}
          </p>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
          <span className={`sync-badge ${isFailed ? 'sync-badge--error' : isWorking ? '' : 'sync-badge--ok'}`}>
            {syncLabel} · Last synced {formatLastSynced(lastSyncedAt)}
          </span>
          <button
            type="button"
            className="btn-secondary"
            disabled={isWorking}
            onClick={() => void refresh()}
            style={{ padding: '8px 14px' }}
          >
            <RefreshCw size={15} className={isWorking ? 'spin' : undefined} />
            {isWorking ? 'Syncing…' : 'Sync now'}
          </button>
        </div>
      </header>

      {isFailed && (
        <div className="hint-banner" style={{ marginBottom: 20 }}>
          {!isOnline
            ? 'You are offline. Shown totals may be stale until you reconnect and sync.'
            : (error ?? 'Sync failed. Shown totals may be stale until sync succeeds.')}
        </div>
      )}

      <div className="dashboard-grid">
        <div
          className="glass-card"
          style={{ gridColumn: '1 / -1', background: 'linear-gradient(135deg, rgba(59, 130, 246, 0.2), rgba(30, 41, 59, 0.8))' }}
        >
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
            <h3 style={{ color: 'var(--text-muted)', fontSize: '14px', textTransform: 'uppercase', letterSpacing: '1px', fontWeight: 600 }}>
              Total Balance
            </h3>
            {isStale && (
              <span className="sync-badge sync-badge--error">
                Stale — {phase === 'conflict' ? 'sync conflict' : !isOnline ? 'offline' : 'sync failed'}
              </span>
            )}
          </div>
          {totalsByCurrency.size === 0 ? (
            <div className="stat-value" style={{ fontSize: '20px' }}>
              No accounts yet
            </div>
          ) : (
            [...totalsByCurrency.entries()].map(([currency, amountMinor]) => (
              <div className="stat-value" key={currency} style={isStale ? { opacity: 0.72 } : undefined}>
                {formatMoney({ amountMinor, currency }, locale)}
              </div>
            ))
          )}
          {(monthIncomeMinor > 0 || monthExpenseMinor > 0) && (
            <div style={{ display: 'flex', gap: 12, marginTop: 14, flexWrap: 'wrap' }}>
              <div style={{ padding: '8px 14px', borderRadius: 12, background: 'rgba(142,217,159,0.12)', border: '1px solid rgba(142,217,159,0.28)' }}>
                <div style={{ fontSize: 11, color: 'var(--text-muted)', fontWeight: 700 }}>Income (this month)</div>
                <div style={{ fontSize: 15, fontWeight: 800, color: 'var(--positive)' }}>
                  +{formatMoney({ amountMinor: monthIncomeMinor, currency: displayCurrency }, locale)}
                </div>
              </div>
              <div style={{ padding: '8px 14px', borderRadius: 12, background: 'rgba(255,180,171,0.12)', border: '1px solid rgba(255,180,171,0.28)' }}>
                <div style={{ fontSize: 11, color: 'var(--text-muted)', fontWeight: 700 }}>Expense (this month)</div>
                <div style={{ fontSize: 15, fontWeight: 800, color: 'var(--negative)' }}>
                  -{formatMoney({ amountMinor: monthExpenseMinor, currency: displayCurrency }, locale)}
                </div>
              </div>
              {savingsPct !== null && (
                <div style={{ padding: '8px 14px', borderRadius: 12, background: netSavedMinor < 0 ? 'rgba(255,180,171,0.12)' : 'rgba(142,217,159,0.12)', border: netSavedMinor < 0 ? '1px solid rgba(255,180,171,0.28)' : '1px solid rgba(142,217,159,0.28)' }}>
                  <div style={{ fontSize: 11, color: 'var(--text-muted)', fontWeight: 700 }}>Savings rate</div>
                  <div style={{ fontSize: 15, fontWeight: 800, color: netSavedMinor < 0 ? 'var(--negative)' : 'var(--positive)' }}>
                    {savingsPct}% · {netSavedMinor > 0 ? '+' : ''}{formatMoney({ amountMinor: netSavedMinor, currency: displayCurrency }, locale)}
                  </div>
                </div>
              )}
            </div>
          )}
        </div>

        <div className="glass-card">
          <h3 style={{ color: 'var(--text-muted)', fontSize: '14px', fontWeight: 600, marginBottom: '16px' }}>
            Recent Transactions
          </h3>
          {recent.length === 0 ? (
            <p style={{ color: 'var(--text-muted)' }}>No transactions yet.</p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column' }}>
              {recent.map((t) => {
                const meta = transactionDisplayMeta(t);
                return (
                  <div key={t.id} className="transaction-row">
                    <div style={{ display: 'flex', alignItems: 'center', gap: '16px' }}>
                      <div style={{ width: 40, height: 40, borderRadius: 12, background: 'var(--glass)', display: 'flex', alignItems: 'center', justifyContent: 'center', flexShrink: 0 }}>
                        <Receipt size={20} color="var(--primary)" />
                      </div>
                      <div>
                        <div style={{ fontWeight: 600 }}>
                          {t.name || categoryById.get(t.categoryId ?? '')?.name || t.type}
                        </div>
                        <div style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                          {accounts.find((a) => a.id === t.accountId)?.name ?? 'Unknown account'} ·{' '}
                          {new Date(t.occurredAt).toLocaleDateString(normalizeLocale(locale))}
                        </div>
                      </div>
                    </div>
                    <div style={{ fontWeight: 600, color: meta.color }}>
                      {formatTransactionAmount(t, locale)}
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>

        <div className="glass-card">
          <h3 style={{ color: 'var(--text-muted)', fontSize: '14px', fontWeight: 600, marginBottom: '16px' }}>
            Categories (net this month)
          </h3>
          {invalidSplits && (
            <p role="alert" className="hint-banner">
              Category totals are incomplete: a split is invalid. Review it in the app.
            </p>
          )}
          {topCategories.length === 0 ? (
            <p style={{ color: 'var(--text-muted)' }}>No categorized activity yet this month.</p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
              {topCategories.map(({ categoryId, category, amountMinor }) => {
                const isPositive = amountMinor > 0;
                const toneColor = isPositive ? 'var(--positive)' : 'var(--negative)';
                const dotColor = toneColor;
                return (
                  <div key={category?.id ?? categoryId}>
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '8px', fontSize: '14px', gap: 8 }}>
                      <span style={{ display: 'inline-flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
                        <span style={{ width: 9, height: 9, borderRadius: '50%', background: dotColor, flexShrink: 0 }} />
                        <span>{category?.name ?? 'Uncategorized'}</span>
                      </span>
                      <span style={{ fontWeight: 700, color: toneColor }}>
                        {isPositive ? '+' : ''}
                        {formatMoney({ amountMinor, currency: displayCurrency }, locale)}
                      </span>
                    </div>
                    <div style={{ height: 8, background: 'var(--glass)', borderRadius: 999, overflow: 'hidden' }}>
                      <div
                        style={{
                          width: `${Math.min(100, (Math.abs(amountMinor) / maxCategoryAbs) * 100)}%`,
                          height: '100%',
                          background: toneColor,
                          borderRadius: 999,
                        }}
                      />
                    </div>
                  </div>
                );
              })}
            </div>
          )}
          {unconvertedSpendByCurrency.size > 0 && (
            <p style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 12 }}>
              Excluded (no FX rate to {displayCurrency}):{' '}
              {[...unconvertedSpendByCurrency.entries()]
                .map(([currency, amountMinor]) => formatMoney({ amountMinor, currency }, locale))
                .join(', ')}
            </p>
          )}
        </div>

        <div className="glass-card">
          <h3 style={{ color: 'var(--text-muted)', fontSize: '14px', fontWeight: 600, marginBottom: '16px' }}>
            Account groups
          </h3>
          {accountGroups.length === 0 ? (
            <p style={{ color: 'var(--text-muted)' }}>No active accounts yet.</p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
              {accountGroups.map((group) => {
                const isNegative = group.amountMinor < 0;
                const toneColor = isNegative ? 'var(--negative)' : 'var(--positive)';
                return (
                  <div key={group.label}>
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '6px', fontSize: '14px', gap: 8 }}>
                      <span>
                        <strong>{group.label}</strong>{' '}
                        <span style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                          · {group.count === 1 ? '1 account' : `${group.count} accounts`}
                        </span>
                      </span>
                      <span style={{ fontWeight: 700, color: toneColor }}>
                        {formatMoney({ amountMinor: group.amountMinor, currency: displayCurrency }, locale)}
                      </span>
                    </div>
                    <div style={{ height: 8, background: 'var(--glass)', borderRadius: 999, overflow: 'hidden' }}>
                      <div
                        style={{
                          width: `${Math.min(100, (Math.abs(group.amountMinor) / maxGroupAbs) * 100)}%`,
                          height: '100%',
                          background: toneColor,
                          borderRadius: 999,
                        }}
                      />
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
