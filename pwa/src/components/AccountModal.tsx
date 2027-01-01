import { X } from 'lucide-react';
import { useDialogFocus } from './useDialogFocus.ts';
import { useEffect, useId, useState } from 'react';
import {
  accountToFormValue,
  cashOpeningPockets,
  cashPocketAmount,
  currencyIsLocked,
  editsCashPocket,
  type AccountFormValue,
} from '../lib/accountEdit.ts';
import type { Account } from '../lib/ledgerTypes.ts';
import {
  currencyInputStep,
  isValidCurrencyCode,
  majorToMinor,
  minorToMajorString,
} from '../lib/money.ts';

export type { AccountFormValue };
// oxlint-disable-next-line react/only-export-components
export { accountToFormValue };

const ACCOUNT_TYPES = ['bank', 'cash', 'card', 'credit_card', 'wallet', 'investment', 'loan', 'other'];

function formatTypeLabel(type: string): string {
  const spaced = type.replace(/_/g, ' ');
  return spaced ? spaced[0]!.toUpperCase() + spaced.slice(1) : type;
}

interface Props {
  initial: AccountFormValue;
  isEditing: boolean;
  /** The stored account being edited, for its cash pockets. */
  account?: Account;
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
  account,
  hasEncryptedDetails,
  hasHistory = false,
  onCancel,
  onSubmit,
  onArchiveToggle,
  isArchived,
  onDelete,
}: Props) {
  const titleId = useId();
  const dialogRef = useDialogFocus();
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

  const locked = isEditing && currencyIsLocked(initial.type, value.type, hasHistory);
  const pocketMode = account != null && editsCashPocket(account, value.type, hasHistory);

  const handleTypeChange = (type: string) => {
    setFormError(null);
    setValue((prev) =>
      isEditing && currencyIsLocked(initial.type, type, hasHistory)
        ? { ...prev, type, currency: initial.currency, openingBalanceMajor: initial.openingBalanceMajor }
        : { ...prev, type },
    );
  };

  const handleCurrencyChange = (raw: string) => {
    const currency = raw.toUpperCase();
    setFormError(null);
    setValue((prev) =>
      pocketMode && account && isValidCurrencyCode(currency)
        ? {
            ...prev,
            currency,
            openingBalanceMajor: minorToMajorString(cashPocketAmount(account, currency), currency),
          }
        : { ...prev, currency },
    );
  };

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
      ref={dialogRef}
      tabIndex={-1}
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
          <select value={value.type} onChange={(e) => handleTypeChange(e.target.value)}>
            {typeOptions.map((t) => (
              <option key={t} value={t}>
                {formatTypeLabel(t)}
              </option>
            ))}
          </select>
        </label>

        <label className="field">
          <span>Currency{locked ? ' (locked: has history)' : pocketMode ? ' pocket' : ''}</span>
          <input
            required
            type="text"
            maxLength={3}
            pattern="[A-Za-z]{3}"
            placeholder="USD"
            disabled={locked}
            style={{ textTransform: 'uppercase' }}
            value={value.currency}
            onChange={(e) => handleCurrencyChange(e.target.value)}
          />
        </label>
        {pocketMode && account && (
          <p className="hint-banner">
            Cash pockets:{' '}
            {cashOpeningPockets(account)
              .map((p) => `${p.currency.toUpperCase()} ${minorToMajorString(p.amountMinor, p.currency)}`)
              .join(' · ')}
            . Enter a currency to edit its opening amount or add a pocket; the others stay as they are.
          </p>
        )}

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
