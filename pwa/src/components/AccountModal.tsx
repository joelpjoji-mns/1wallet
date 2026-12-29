import { X } from 'lucide-react';
import { useEffect, useId, useState } from 'react';
import type { Account } from '../lib/ledgerTypes.ts';
import {
  currencyInputStep,
  isValidCurrencyCode,
  majorToMinor,
  minorToMajorString,
} from '../lib/money.ts';

export interface AccountFormValue {
  id?: string;
  name: string;
  type: string;
  currency: string;
  openingBalanceMajor: string;
  institution: string;
  groupName: string;
  includeInTotals: boolean;
  includeInReports: boolean;
  includeInNetWorth: boolean;
  showOnHome: boolean;
}

// oxlint-disable-next-line react/only-export-components
export function accountToFormValue(a?: Account, defaultCurrency = 'USD'): AccountFormValue {
  if (!a) {
    const currency = isValidCurrencyCode(defaultCurrency) ? defaultCurrency.trim().toUpperCase() : 'USD';
    return {
      name: '',
      type: 'bank',
      currency,
      openingBalanceMajor: minorToMajorString(0, currency),
      institution: '',
      groupName: '',
      includeInTotals: true,
      includeInReports: true,
      includeInNetWorth: true,
      showOnHome: true,
    };
  }
  return {
    id: a.id,
    name: a.name,
    type: a.type,
    currency: a.currency.toUpperCase(),
    openingBalanceMajor: minorToMajorString(a.openingBalance.amountMinor, a.currency),
    institution: a.institution ?? '',
    groupName: a.groupName ?? '',
    includeInTotals: a.includeInTotals,
    includeInReports: a.includeInReports,
    includeInNetWorth: a.includeInNetWorth,
    showOnHome: a.showOnHome,
  };
}

const ACCOUNT_TYPES = ['bank', 'cash', 'card', 'credit_card', 'wallet', 'investment', 'loan', 'other'];

function formatTypeLabel(type: string): string {
  const spaced = type.replace(/_/g, ' ');
  return spaced ? spaced[0]!.toUpperCase() + spaced.slice(1) : type;
}

interface Props {
  initial: AccountFormValue;
  isEditing: boolean;
  hasEncryptedDetails: boolean;
  hasHistory?: boolean;
  onCancel: () => void;
  /** Returns an error string to keep the modal open, or `null`/`void` on success. */
  onSubmit: (value: AccountFormValue) => string | null | void;
  onArchiveToggle?: () => void;
  isArchived?: boolean;
  onDelete?: () => void;
}

export function AccountModal({
  initial,
  isEditing,
  hasEncryptedDetails,
  hasHistory = false,
  onCancel,
  onSubmit,
  onArchiveToggle,
  isArchived,
  onDelete,
}: Props) {
  const titleId = useId();
  const [value, setValue] = useState<AccountFormValue>(initial);
  const [formError, setFormError] = useState<string | null>(null);
  const set = <K extends keyof AccountFormValue>(key: K, v: AccountFormValue[K]) => {
    setFormError(null);
    setValue((prev) => ({ ...prev, [key]: v }));
  };

  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onCancel();
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [onCancel]);

  const typeOptions = ACCOUNT_TYPES.includes(value.type)
    ? ACCOUNT_TYPES
    : [value.type, ...ACCOUNT_TYPES];

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const trimmedName = value.name.trim();
    if (!trimmedName) {
      setFormError('Account name is required.');
      return;
    }
    const currency = value.currency.trim().toUpperCase();
    if (!isValidCurrencyCode(currency)) {
      setFormError('Currency must be a 3-letter ISO code (for example USD, EUR, JPY, KWD).');
      return;
    }
    const parsedBalance = majorToMinor(value.openingBalanceMajor, currency);
    if ('error' in parsedBalance) {
      setFormError(parsedBalance.error);
      return;
    }
    const parentError = onSubmit({ ...value, name: trimmedName, currency });
    if (parentError) {
      setFormError(parentError);
    }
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
          <h2 id={titleId}>{isEditing ? 'Edit account' : 'Add account'}</h2>
          <button type="button" className="icon-btn" onClick={onCancel} aria-label="Close">
            <X size={18} />
          </button>
        </div>

        {formError && (
          <p className="form-error" role="alert">
            {formError}
          </p>
        )}

        {hasEncryptedDetails && (
          <p className="hint-banner">
            🔒 This account has device-encrypted details (e.g. card number) that were added on a
            phone. They can't be read or edited from the web for security reasons, and are kept
            unchanged when you save.
          </p>
        )}

        <label className="field">
          <span>Name</span>
          <input required type="text" value={value.name} onChange={(e) => set('name', e.target.value)} />
        </label>

        <label className="field">
          <span>Type</span>
          <select value={value.type} onChange={(e) => set('type', e.target.value)}>
            {typeOptions.map((t) => (
              <option key={t} value={t}>
                {formatTypeLabel(t)}
              </option>
            ))}
          </select>
        </label>

        <label className="field">
          <span>Currency{hasHistory && value.type !== 'cash' ? ' (locked: has history)' : ''}</span>
          <input
            required
            type="text"
            maxLength={3}
            pattern="[A-Za-z]{3}"
            placeholder="USD"
            disabled={hasHistory && value.type !== 'cash'}
            style={{ textTransform: 'uppercase' }}
            value={value.currency}
            onChange={(e) => set('currency', e.target.value.toUpperCase())}
          />
        </label>

        <label className="field">
          <span>Opening balance ({isValidCurrencyCode(value.currency) ? value.currency.toUpperCase() : '—'})</span>
          <input
            required
            type="number"
            step={currencyInputStep(value.currency || 'USD')}
            value={value.openingBalanceMajor}
            onChange={(e) => set('openingBalanceMajor', e.target.value)}
          />
        </label>

        <label className="field">
          <span>Institution</span>
          <input type="text" value={value.institution} onChange={(e) => set('institution', e.target.value)} />
        </label>

        <label className="field">
          <span>Group</span>
          <input type="text" value={value.groupName} onChange={(e) => set('groupName', e.target.value)} />
        </label>

        <div className="checkbox-grid">
          <label className="checkbox-field">
            <input
              type="checkbox"
              checked={value.includeInTotals}
              onChange={(e) => set('includeInTotals', e.target.checked)}
            />
            Include in totals
          </label>
          <label className="checkbox-field">
            <input
              type="checkbox"
              checked={value.includeInNetWorth}
              onChange={(e) => set('includeInNetWorth', e.target.checked)}
            />
            Include in net worth
          </label>
          <label className="checkbox-field">
            <input
              type="checkbox"
              checked={value.includeInReports}
              onChange={(e) => set('includeInReports', e.target.checked)}
            />
            Include in reports
          </label>
          <label className="checkbox-field">
            <input
              type="checkbox"
              checked={value.showOnHome}
              onChange={(e) => set('showOnHome', e.target.checked)}
            />
            Show on home
          </label>
        </div>

        <div className="modal-actions">
          {isEditing && onDelete && (
            <button type="button" className="btn-danger" onClick={onDelete}>
              Delete
            </button>
          )}
          {isEditing && onArchiveToggle && (
            <button type="button" className="btn-secondary" onClick={onArchiveToggle}>
              {isArchived ? 'Unarchive' : 'Archive'}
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
