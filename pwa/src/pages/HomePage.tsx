import { useEffect, useMemo, useState } from 'react';
import { Receipt, RefreshCw } from 'lucide-react';
import { useWalletData } from '../context/WalletDataContext';
import { normalizeLocale } from '../lib/money';
import {
  accountBalance,
  accountBalanceMap,
  convertForDisplayWithFallback,
  EXPENSE_TYPES,
  formatMoney,
  formatTransactionAmount,
  INACTIVE_STATUSES,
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

  const { topCategories, unconvertedSpendByCurrency } = useMemo(() => {
    const spend = new Map<string, number>();
    const unconverted = new Map<string, number>();
    for (const t of transactions) {
      if (!EXPENSE_TYPES.has(t.type)) continue;
      if (INACTIVE_STATUSES.has(t.status) || t.isExcludedFromReports) continue;
      const time = Date.parse(t.occurredAt);
      if (Number.isNaN(time) || time < monthStart) continue;
      if (!t.categoryId) continue;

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
      );
      if (converted === null) {
        const code = t.amount.currency.toUpperCase();
        unconverted.set(code, (unconverted.get(code) ?? 0) + rawAbs);
        continue;
      }
      spend.set(t.categoryId, (spend.get(t.categoryId) ?? 0) + converted);
    }
    const items = [...spend.entries()]
      .sort((a, b) => b[1] - a[1])
      .slice(0, 4)
      .map(([categoryId, amountMinor]) => ({
        categoryId,
        category: categoryById.get(categoryId),
        amountMinor,
      }));
    return { topCategories: items, unconvertedSpendByCurrency: unconverted };
  }, [transactions, monthStart, categoryById, displayCurrency, exchangeRates, baseCurrency]);

  const maxCategorySpend = topCategories[0]?.amountMinor || 1;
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
            Top Categories (this month)
          </h3>
          {topCategories.length === 0 ? (
            <p style={{ color: 'var(--text-muted)' }}>No categorized spending yet this month.</p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
              {topCategories.map(({ categoryId, category, amountMinor }) => (
                <div key={category?.id ?? categoryId}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '8px', fontSize: '14px' }}>
                    <span>{category?.name ?? 'Uncategorized'}</span>
                    <span style={{ fontWeight: 600 }}>{formatMoney({ amountMinor, currency: displayCurrency }, locale)}</span>
                  </div>
                  <div style={{ height: 6, background: 'var(--glass)', borderRadius: 3, overflow: 'hidden' }}>
                    <div
                      style={{
                        width: `${Math.min(100, (amountMinor / maxCategorySpend) * 100)}%`,
                        height: '100%',
                        background: 'var(--primary)',
                        borderRadius: 3,
                      }}
                    />
                  </div>
                </div>
              ))}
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
      </div>
    </div>
  );
}
