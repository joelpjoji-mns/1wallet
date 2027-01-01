import { useMemo, useState } from 'react';
import { Plus, Search } from 'lucide-react';
import { useWalletData } from '../context/WalletDataContext';
import {
  formatTransactionAmount,
  sortedTransactions,
  transactionDisplayMeta,
} from '../lib/ledgerSelectors';
import { generateId } from '../lib/id';
import type { TransactionRecord } from '../lib/ledgerTypes';
import { normalizeLocale } from '../lib/money';
import { buildTransactionPatch } from '../lib/transactionEdit';
import {
  TransactionModal,
  transactionToFormValue,
  type TransactionFormValue,
} from '../components/TransactionModal';

export function HistoryPage() {
  const { snapshot, phase, addTransaction, updateTransaction, deleteTransaction, addCategory } =
    useWalletData();
  const { accounts, categories, transactions, preferences, exchangeRates } = snapshot;
  const locale = preferences.locale || 'en-US';
  const baseCurrency = (preferences.baseCurrency || 'USD').toUpperCase();

  const [search, setSearch] = useState('');
  const [accountFilter, setAccountFilter] = useState('');
  const [editing, setEditing] = useState<TransactionRecord | null>(null);
  const [showModal, setShowModal] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  const categoryById = useMemo(() => new Map(categories.map((c) => [c.id, c] as const)), [categories]);
  const accountById = useMemo(() => new Map(accounts.map((a) => [a.id, a] as const)), [accounts]);
  const defaultAccount = useMemo(
    () => accounts.find((a) => !a.isArchived && !a.isDeleted),
    [accounts],
  );

  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    return sortedTransactions(transactions, { includeScheduled: true }).filter((t) => {
      if (preferences.hideSkippedInHistory && t.status === 'void') {
        return false;
      }
      if (accountFilter && t.accountId !== accountFilter && t.counterAccountId !== accountFilter) {
        return false;
      }
      if (!term) return true;
      const tagsText = (t.tags ?? []).join(' ');
      const haystack = `${t.name ?? ''} ${t.notes ?? ''} ${categoryById.get(t.categoryId ?? '')?.name ?? ''} ${tagsText}`.toLowerCase();
      return haystack.includes(term);
    });
  }, [transactions, search, accountFilter, categoryById, preferences.hideSkippedInHistory]);

  const handleSubmit = (value: TransactionFormValue): string | null => {
    if (phase === 'loading') {
      return 'Wallet is still loading from the cloud. Please wait a moment before saving.';
    }
    const existing = value.id ? transactions.find((t) => t.id === value.id) : undefined;
    const result = buildTransactionPatch({
      input: value,
      existing,
      // Compare with the form as it was opened, so only fields changed in
      // this dialog are written, even if another device edited the record.
      baseline: editing && editing.id === value.id ? transactionToFormValue(editing) : undefined,
      accounts,
      exchangeRates,
      baseCurrency,
      transactions,
    });
    if ('error' in result) return result.error;
    const { patch, notice: fxNotice } = result;

    if (value.id) {
      void updateTransaction(value.id, patch);
    } else {
      const newTx: TransactionRecord = {
        id: generateId('tx'),
        source: 'manual',
        attachments: [],
        recurrenceInterval: 1,
        isReimbursable: false,
        isTaxDeductible: false,
        isExcludedFromReports: false,
        ...patch,
      } as TransactionRecord;
      void addTransaction(newTx);
    }
    setNotice(fxNotice);
    setShowModal(false);
    setEditing(null);
    return null;
  };

  const handleCreateCategory = (name: string, kind: string): string => {
    const id = generateId('cat');
    void addCategory({ id, name, kind, isArchived: false, sortOrder: categories.length });
    return id;
  };

  return (
    <div className="section-panel">
      <header className="section-header">
        <div>
          <h1>History</h1>
          <p>Browse every synced transaction and receipt.</p>
        </div>
        <button
          type="button"
          className="btn-primary"
          disabled={phase === 'loading'}
          onClick={() => {
            setEditing(null);
            setShowModal(true);
          }}
        >
          <Plus size={18} /> Add transaction
        </button>
      </header>

      {notice && (
        <div className="hint-banner" style={{ marginBottom: 16 }}>
          {notice}
        </div>
      )}

      <div className="glass-card" style={{ display: 'flex', gap: 12, marginBottom: 20, flexWrap: 'wrap' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8, flex: 1, minWidth: 220 }}>
          <Search size={18} color="var(--text-muted)" />
          <input
            type="text"
            placeholder="Search name, notes, category, tags…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            style={{ background: 'transparent', border: 'none', color: 'inherit', width: '100%', outline: 'none' }}
          />
        </div>
        <select value={accountFilter} onChange={(e) => setAccountFilter(e.target.value)}>
          <option value="">All accounts</option>
          {accounts.map((a) => (
            <option key={a.id} value={a.id}>
              {a.name}
            </option>
          ))}
        </select>
      </div>

      <div className="glass-card">
        {filtered.length === 0 ? (
          <p style={{ color: 'var(--text-muted)' }}>No transactions match.</p>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            {filtered.map((t) => {
              const meta = transactionDisplayMeta(t);
              return (
                <button
                  key={t.id}
                  type="button"
                  className="transaction-row transaction-row--button"
                  onClick={() => {
                    setEditing(t);
                    setShowModal(true);
                  }}
                >
                  <div>
                    <div style={{ fontWeight: 600 }}>
                      {t.name || categoryById.get(t.categoryId ?? '')?.name || t.type}
                    </div>
                    <div style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                      {accountById.get(t.accountId)?.name ?? 'Unknown'} ·{' '}
                      {new Date(t.occurredAt).toLocaleString(normalizeLocale(locale))} · {t.status}
                    </div>
                  </div>
                  <div style={{ fontWeight: 600, color: meta.color }}>
                    {formatTransactionAmount(t, locale)}
                  </div>
                </button>
              );
            })}
          </div>
        )}
      </div>

      {showModal && (
        <TransactionModal
          accounts={accounts}
          categories={categories}
          initial={transactionToFormValue(
            editing ?? undefined,
            defaultAccount?.id ?? '',
            defaultAccount?.currency ?? baseCurrency,
          )}
          isEditing={editing != null}
          onCancel={() => {
            setShowModal(false);
            setEditing(null);
          }}
          onSubmit={handleSubmit}
          onDelete={
            editing
              ? () => {
                  if (phase === 'loading') {
                    setNotice('Wallet is still loading from the cloud. Please wait before deleting.');
                    return;
                  }
                  void deleteTransaction(editing.id);
                  setShowModal(false);
                  setEditing(null);
                }
              : undefined
          }
          onCreateCategory={handleCreateCategory}
        />
      )}
    </div>
  );
}
