import { X } from 'lucide-react';
import { useEffect, useId, useState } from 'react';
import {
  COUNTER_ACCOUNT_TYPES,
  INCOME_TYPES,
} from '../lib/ledgerSelectors.ts';
import {
  VALID_TRANSACTION_STATUSES,
  type Account,
  type TransactionRecord,
} from '../lib/ledgerTypes.ts';
import {
  currencyInputStep,
  majorToMinor,
  minorToMajorString,
} from '../lib/money.ts';

export interface TransactionFormValue {
  id?: string;
  type: string;
  status: string;
  accountId: string;
  counterAccountId: string;
  categoryId: string;
  amountMajor: string;
  counterAmountMajor: string;
  currency: string;
  occurredAt: string;
  name: string;
  notes: string;
  recurrenceFrequency: string;
}

function toDatetimeLocal(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  const pad = (n: number) => n.toString().padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function categoryKindForType(type: string): 'income' | 'expense' | null {
  if (type === 'transfer' || type === 'card_payment') return null;
  return INCOME_TYPES.has(type) ? 'income' : 'expense';
}

function formatLabel(raw: string): string {
  const spaced = raw.replace(/_/g, ' ');
  return spaced ? spaced[0]!.toUpperCase() + spaced.slice(1) : raw;
}

// oxlint-disable-next-line react/only-export-components
export function transactionToFormValue(
  t?: TransactionRecord,
  defaultAccountId = '',
  defaultCurrency = 'USD',
): TransactionFormValue {
  if (!t) {
    return {
      type: 'expense',
      status: 'cleared',
      accountId: defaultAccountId,
      counterAccountId: '',
      categoryId: '',
      amountMajor: '',
      counterAmountMajor: '',
      currency: (defaultCurrency || 'USD').toUpperCase(),
      occurredAt: toDatetimeLocal(new Date().toISOString()),
      name: '',
      notes: '',
      recurrenceFrequency: '',
    };
  }
  const signedMinor = t.type === 'adjustment' ? t.amount.amountMinor : Math.abs(t.amount.amountMinor);
  return {
    id: t.id,
    type: t.type,
    status: t.status,
    accountId: t.accountId,
    counterAccountId: t.counterAccountId ?? '',
    categoryId: t.categoryId ?? '',
    amountMajor: minorToMajorString(signedMinor, t.amount.currency),
    counterAmountMajor: t.counterAmount
      ? minorToMajorString(Math.abs(t.counterAmount.amountMinor), t.counterAmount.currency)
      : '',
    currency: t.amount.currency.toUpperCase(),
    occurredAt: toDatetimeLocal(t.occurredAt),
    name: t.name ?? '',
    notes: t.notes ?? '',
    recurrenceFrequency: t.recurrenceFrequency ?? '',
  };
}

interface Props {
  accounts: Account[];
  categories: { id: string; name: string; kind: string; isArchived?: boolean }[];
  initial: TransactionFormValue;
  isEditing: boolean;
  onCancel: () => void;
  /** Returns an error string to keep the modal open, or `null`/`void` on success. */
  onSubmit: (value: TransactionFormValue) => string | null | void;
  onDelete?: () => void;
  onCreateCategory: (name: string, kind: string) => string;
}

const PRIMARY_TYPES = ['expense', 'income', 'transfer'];

export function TransactionModal({
  accounts,
  categories,
  initial,
  isEditing,
  onCancel,
  onSubmit,
  onDelete,
  onCreateCategory,
}: Props) {
  const titleId = useId();
  const [value, setValue] = useState<TransactionFormValue>(initial);
  const [newCategoryName, setNewCategoryName] = useState('');
  const [formError, setFormError] = useState<string | null>(null);

  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onCancel();
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [onCancel]);

  // Exclude archived and soft-deleted accounts from selection, while preserving
  // the account(s) already referenced by an edited transaction.
  const selectableAccounts = accounts.filter(
    (a) =>
      (!a.isArchived && !a.isDeleted) ||
      a.id === initial.accountId ||
      a.id === initial.counterAccountId,
  );
  const accountById = new Map(accounts.map((a) => [a.id, a] as const));
  const selectedAccount = accountById.get(value.accountId);
  const counterAccount = accountById.get(value.counterAccountId);
  const effectiveCurrency = (selectedAccount?.currency ?? value.currency ?? 'USD').toUpperCase();
  const isCounterType = COUNTER_ACCOUNT_TYPES.has(value.type);
  const counterCurrency = counterAccount?.currency.toUpperCase() ?? '';
  const isCrossCurrencyCounter =
    isCounterType && Boolean(counterCurrency) && counterCurrency !== effectiveCurrency;

  const categoryKind = categoryKindForType(value.type);
  const availableCategories = categoryKind
    ? categories.filter((c) => c.kind === categoryKind && (!c.isArchived || c.id === value.categoryId))
    : [];

  const typeTabs = PRIMARY_TYPES.includes(initial.type)
    ? PRIMARY_TYPES
    : [...PRIMARY_TYPES, initial.type];

  const statusOptions = (VALID_TRANSACTION_STATUSES as readonly string[]).includes(value.status)
    ? [...VALID_TRANSACTION_STATUSES]
    : [value.status, ...VALID_TRANSACTION_STATUSES];

  const set = <K extends keyof TransactionFormValue>(key: K, v: TransactionFormValue[K]) => {
    setFormError(null);
    setValue((prev) => ({ ...prev, [key]: v }));
  };

  const handleTypeChange = (nextType: string) => {
    setFormError(null);
    setNewCategoryName('');
    setValue((prev) => {
      const prevKind = categoryKindForType(prev.type);
      const nextKind = categoryKindForType(nextType);
      const shouldClearCategory = prevKind !== nextKind;
      const shouldClearCounter = !COUNTER_ACCOUNT_TYPES.has(nextType);
      return {
        ...prev,
        type: nextType,
        categoryId: shouldClearCategory ? '' : prev.categoryId,
        counterAccountId: shouldClearCounter ? '' : prev.counterAccountId,
        counterAmountMajor: shouldClearCounter ? '' : prev.counterAmountMajor,
      };
    });
  };

  const handleAccountChange = (id: string) => {
    const acc = accountById.get(id);
    setFormError(null);
    setValue((prev) => ({
      ...prev,
      accountId: id,
      currency: acc ? acc.currency.toUpperCase() : prev.currency,
      counterAccountId: prev.counterAccountId === id ? '' : prev.counterAccountId,
    }));
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!value.accountId) {
      setFormError('Please select an account.');
      return;
    }
    if (isCounterType && !value.counterAccountId) {
      setFormError('Please select a destination account.');
      return;
    }
    if (isCounterType && value.counterAccountId === value.accountId) {
      setFormError('Source and destination accounts must be different.');
      return;
    }
    const parsedAmount = majorToMinor(value.amountMajor, effectiveCurrency);
    if ('error' in parsedAmount) {
      setFormError(parsedAmount.error);
      return;
    }
    if (value.type !== 'adjustment' && parsedAmount.amountMinor < 0) {
      setFormError('Amount cannot be negative for this transaction type.');
      return;
    }
    if (isCrossCurrencyCounter && value.counterAmountMajor.trim() !== '') {
      const parsedCounter = majorToMinor(value.counterAmountMajor, counterCurrency);
      if ('error' in parsedCounter) {
        setFormError(`Destination amount: ${parsedCounter.error}`);
        return;
      }
      if (parsedCounter.amountMinor < 0) {
        setFormError('Destination amount cannot be negative.');
        return;
      }
    }
    if (!value.occurredAt || Number.isNaN(Date.parse(value.occurredAt))) {
      setFormError('Please enter a valid date and time.');
      return;
    }

    let categoryId = categoryKind ? value.categoryId : '';
    if (categoryKind && newCategoryName.trim()) {
      categoryId = onCreateCategory(newCategoryName.trim(), categoryKind);
    }
    const parentError = onSubmit({
      ...value,
      currency: effectiveCurrency,
      categoryId,
    });
    if (parentError) {
      setFormError(parentError);
    }
  };

  const accountOptionLabel = (a: Account) => {
    const flags: string[] = [];
    if (a.isDeleted) flags.push('deleted');
    else if (a.isArchived) flags.push('archived');
    return flags.length > 0 ? `${a.name} (${flags.join(', ')})` : a.name;
  };

  return (
    <div
      className="modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby={titleId}
      onClick={(e) => {
        if (e.target === e.currentTarget) onCancel();
      }}
    >
      <form className="glass-card modal-card" onSubmit={handleSubmit} noValidate>
        <div className="modal-header">
          <h2 id={titleId}>{isEditing ? 'Edit transaction' : 'Add transaction'}</h2>
          <button type="button" className="icon-btn" onClick={onCancel} aria-label="Close">
            <X size={18} />
          </button>
        </div>

        {formError && (
          <p className="form-error" role="alert">
            {formError}
          </p>
        )}

        <div className="segmented" style={{ flexWrap: 'wrap' }}>
          {typeTabs.map((t) => (
            <button
              key={t}
              type="button"
              className={`segmented__item ${value.type === t ? 'active' : ''}`}
              onClick={() => handleTypeChange(t)}
            >
              {formatLabel(t)}
            </button>
          ))}
        </div>

        <label className="field">
          <span>Amount ({effectiveCurrency})</span>
          <input
            required
            type="number"
            min={value.type === 'adjustment' ? undefined : '0'}
            step={currencyInputStep(effectiveCurrency)}
            inputMode="decimal"
            value={value.amountMajor}
            onChange={(e) => set('amountMajor', e.target.value)}
            placeholder={minorToMajorString(0, effectiveCurrency)}
          />
        </label>

        <label className="field">
          <span>{isCounterType ? 'From account' : 'Account'}</span>
          <select required value={value.accountId} onChange={(e) => handleAccountChange(e.target.value)}>
            <option value="" disabled>
              Select account
            </option>
            {selectableAccounts.map((a) => (
              <option key={a.id} value={a.id}>
                {accountOptionLabel(a)} ({a.currency})
              </option>
            ))}
          </select>
        </label>

        {isCounterType && (
          <label className="field">
            <span>To account</span>
            <select
              required
              value={value.counterAccountId}
              onChange={(e) => set('counterAccountId', e.target.value)}
            >
              <option value="" disabled>
                Select account
              </option>
              {selectableAccounts
                .filter((a) => a.id !== value.accountId)
                .map((a) => (
                  <option key={a.id} value={a.id}>
                    {accountOptionLabel(a)} ({a.currency})
                  </option>
                ))}
            </select>
          </label>
        )}

        {isCrossCurrencyCounter && (
          <label className="field">
            <span>Destination amount ({counterCurrency})</span>
            <input
              type="number"
              min="0"
              step={currencyInputStep(counterCurrency)}
              inputMode="decimal"
              value={value.counterAmountMajor}
              onChange={(e) => set('counterAmountMajor', e.target.value)}
              placeholder={minorToMajorString(0, counterCurrency)}
            />
          </label>
        )}

        {categoryKind && (
          <label className="field">
            <span>Category</span>
            <select value={value.categoryId} onChange={(e) => set('categoryId', e.target.value)}>
              <option value="">Uncategorized</option>
              {availableCategories.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
            <input
              type="text"
              placeholder="Or create a new category…"
              value={newCategoryName}
              onChange={(e) => setNewCategoryName(e.target.value)}
              style={{ marginTop: 8 }}
            />
          </label>
        )}

        <label className="field">
          <span>Name / payee</span>
          <input type="text" value={value.name} onChange={(e) => set('name', e.target.value)} />
        </label>

        <label className="field">
          <span>Date &amp; time</span>
          <input
            required
            type="datetime-local"
            value={value.occurredAt}
            onChange={(e) => set('occurredAt', e.target.value)}
          />
        </label>

        <label className="field">
          <span>Status</span>
          <select value={value.status} onChange={(e) => set('status', e.target.value)}>
            {statusOptions.map((s) => (
              <option key={s} value={s}>
                {formatLabel(s)}
              </option>
            ))}
          </select>
        </label>

        <label className="field">
          <span>Repeats</span>
          <select
            value={value.recurrenceFrequency}
            onChange={(e) => set('recurrenceFrequency', e.target.value)}
          >
            <option value="">Does not repeat</option>
            <option value="daily">Daily</option>
            <option value="weekly">Weekly</option>
            <option value="monthly">Monthly</option>
            <option value="yearly">Yearly</option>
          </select>
        </label>

        <label className="field">
          <span>Notes</span>
          <textarea value={value.notes} onChange={(e) => set('notes', e.target.value)} rows={2} />
        </label>

        <div className="modal-actions">
          {isEditing && onDelete && (
            <button type="button" className="btn-danger" onClick={onDelete}>
              Delete
            </button>
          )}
          <div style={{ flex: 1 }} />
          <button type="button" className="btn-secondary" onClick={onCancel}>
            Cancel
          </button>
          <button type="submit" className="btn-primary">
            Save
          </button>
        </div>
      </form>
    </div>
  );
}
