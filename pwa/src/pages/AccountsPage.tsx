import { useMemo, useState } from 'react';
import { Lock, Plus } from 'lucide-react';
import { useWalletData } from '../context/WalletDataContext';
import {
  accountBalance,
  accountBalanceMap,
  formatMoney,
  unconvertedCashPockets,
} from '../lib/ledgerSelectors';
import { generateId } from '../lib/id';
import type { Account } from '../lib/ledgerTypes';
import { isValidCurrencyCode, majorToMinor } from '../lib/money';
import { AccountModal, accountToFormValue, type AccountFormValue } from '../components/AccountModal';

export function AccountsPage() {
  const { snapshot, phase, addAccount, updateAccount, archiveAccount } = useWalletData();
  const { accounts, transactions, preferences, exchangeRates } = snapshot;
  const locale = preferences.locale || 'en-US';
  const baseCurrency = (preferences.baseCurrency || 'USD').toUpperCase();

  const [editing, setEditing] = useState<Account | null>(null);
  const [showModal, setShowModal] = useState(false);
  const [showArchivedOverride, setShowArchivedOverride] = useState<boolean | null>(null);
  const [showExcludedOverride, setShowExcludedOverride] = useState<boolean | null>(null);

  const showArchived = showArchivedOverride ?? (preferences.showArchivedAccounts ?? false);
  const showExcluded = showExcludedOverride ?? (preferences.showExcludedAccounts ?? true);

  const balances = useMemo(
    () => accountBalanceMap(accounts, transactions, exchangeRates, baseCurrency),
    [accounts, transactions, exchangeRates, baseCurrency],
  );
  // Soft-deleted accounts stay in the snapshot only for transaction history.
  const visible = accounts.filter(
    (a) =>
      !a.isDeleted &&
      (showArchived || !a.isArchived) &&
      (showExcluded || a.includeInTotals),
  );

  const handleSubmit = (value: AccountFormValue): string | null => {
    if (phase === 'loading') {
      return 'Wallet is still loading from the cloud. Please wait a moment before saving.';
    }
    const currency = value.currency.trim().toUpperCase();
    if (!isValidCurrencyCode(currency)) {
      return 'Currency must be a 3-letter ISO code (for example USD, EUR, JPY, KWD).';
    }
    const parsedBalance = majorToMinor(value.openingBalanceMajor, currency);
    if ('error' in parsedBalance) return parsedBalance.error;
    const openingBalance = { amountMinor: parsedBalance.amountMinor, currency };
    const patch = {
      name: value.name.trim(),
      type: value.type,
      currency,
      openingBalance,
      institution: value.institution || null,
      groupName: value.groupName || null,
      includeInTotals: value.includeInTotals,
      includeInReports: value.includeInReports,
      includeInNetWorth: value.includeInNetWorth,
      showOnHome: value.showOnHome,
    };
    if (value.id) {
      const existing = accounts.find((a) => a.id === value.id);
      const hasHistory = transactions.some(
        (t) => t.accountId === value.id || t.counterAccountId === value.id,
      );
      if (
        existing &&
        value.type !== 'cash' &&
        hasHistory &&
        currency !== existing.currency.toUpperCase()
      ) {
        return 'Cannot change the currency of an account that already has transactions.';
      }
      const nextPatch =
        existing &&
        value.type === 'cash' &&
        existing.openingBalances &&
        existing.openingBalances.length > 0
          ? {
              ...patch,
              openingBalances: existing.openingBalances.some(
                (b) => b.currency.toUpperCase() === currency,
              )
                ? existing.openingBalances.map((b) =>
                    b.currency.toUpperCase() === currency ? openingBalance : b,
                  )
                : [openingBalance, ...existing.openingBalances],
            }
          : patch;
      void updateAccount(value.id, nextPatch);
    } else {
      const newAccount: Account = {
        id: generateId('acc'),
        isArchived: false,
        sortOrder: accounts.length,
        ...patch,
      } as Account;
      void addAccount(newAccount);
    }
    setShowModal(false);
    setEditing(null);
    return null;
  };

  return (
    <div className="section-panel">
      <header className="section-header" style={{ flexWrap: 'wrap', gap: 12 }}>
        <div>
          <h1>Accounts</h1>
          <p>Manage wallets, cards, and balances — synced from your real ledger.</p>
        </div>
        <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
          <button
            type="button"
            className="btn-secondary"
            onClick={() => setShowExcludedOverride(!showExcluded)}
          >
            {showExcluded ? 'Hide excluded' : 'Show excluded'}
          </button>
          <button
            type="button"
            className="btn-secondary"
            onClick={() => setShowArchivedOverride(!showArchived)}
          >
            {showArchived ? 'Hide archived' : 'Show archived'}
          </button>
          <button
            type="button"
            className="btn-primary"
            disabled={phase === 'loading'}
            onClick={() => {
              setEditing(null);
              setShowModal(true);
            }}
          >
            <Plus size={18} /> Add account
          </button>
        </div>
      </header>

      {visible.length === 0 ? (
        <div className="glass-card placeholder-card">
          <p style={{ color: 'var(--text-muted)' }}>No accounts match the current view. Add your first account above.</p>
        </div>
      ) : (
        <div className="dashboard-grid">
          {visible.map((a) => {
            const balance = accountBalance(balances, a);
            const extraPockets = unconvertedCashPockets(a, transactions, exchangeRates, baseCurrency);
            const hasEncrypted = !!a.encryptedDetails && Object.keys(a.encryptedDetails).length > 0;
            return (
              <button
                key={a.id}
                type="button"
                className="glass-card account-card"
                style={{ opacity: a.isArchived ? 0.5 : 1 }}
                onClick={() => {
                  setEditing(a);
                  setShowModal(true);
                }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
                  <div>
                    <h3 style={{ fontSize: 16, fontWeight: 700 }}>{a.name}</h3>
                    <p style={{ fontSize: 12, color: 'var(--text-muted)', textTransform: 'capitalize' }}>
                      {a.type.replace(/_/g, ' ')}
                      {a.institution ? ` · ${a.institution}` : ''}
                      {a.cardLast4 ? ` ···· ${a.cardLast4}` : ''}
                      {a.accountLast4 && !a.cardLast4 ? ` ···· ${a.accountLast4}` : ''}
                    </p>
                  </div>
                  {hasEncrypted && (
                    <span title="Device-encrypted details are unavailable on web" className="secure-badge">
                      <Lock size={16} />
                    </span>
                  )}
                </div>
                <div className="stat-value" style={{ fontSize: 24, marginTop: 12 }}>
                  {formatMoney(balance, locale)}
                </div>
                {extraPockets.length > 0 && (
                  <p style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                    + {extraPockets.map((p) => formatMoney(p, locale)).join(', ')} (no FX rate)
                  </p>
                )}
                {a.isArchived && <p style={{ fontSize: 12, color: 'var(--text-muted)' }}>Archived</p>}
              </button>
            );
          })}
        </div>
      )}

      {showModal && (
        <AccountModal
          initial={accountToFormValue(editing ?? undefined, baseCurrency)}
          isEditing={editing != null}
          hasEncryptedDetails={!!editing?.encryptedDetails && Object.keys(editing.encryptedDetails).length > 0}
          hasHistory={
            editing != null &&
            transactions.some(
              (t) => t.accountId === editing.id || t.counterAccountId === editing.id,
            )
          }
          isArchived={editing?.isArchived}
          onCancel={() => {
            setShowModal(false);
            setEditing(null);
          }}
          onSubmit={handleSubmit}
          onArchiveToggle={
            editing
              ? () => {
                  if (phase === 'loading') return;
                  void archiveAccount(editing.id, !editing.isArchived);
                  setShowModal(false);
                  setEditing(null);
                }
              : undefined
          }
        />
      )}
    </div>
  );
}
