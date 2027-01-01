import {
  emptyLedgerSnapshot,
  type Account,
  type LedgerSnapshot,
  type TransactionRecord,
} from '../ledgerTypes.ts';

export function usd(amountMinor: number) {
  return { amountMinor, currency: 'USD' };
}

export function makeAccount(overrides: Partial<Account> & Pick<Account, 'id'>): Account {
  const currency = overrides.currency ?? 'USD';
  return {
    name: overrides.id,
    type: 'bank',
    currency,
    openingBalance: { amountMinor: 0, currency },
    includeInTotals: true,
    includeInReports: true,
    includeInNetWorth: true,
    showOnHome: true,
    isArchived: false,
    sortOrder: 0,
    ...overrides,
  };
}

export function makeTx(
  overrides: Partial<TransactionRecord> & Pick<TransactionRecord, 'id' | 'accountId'>,
): TransactionRecord {
  const amount = overrides.amount ?? usd(1000);
  return {
    type: 'expense',
    status: 'cleared',
    source: 'manual',
    amount,
    baseAmount: amount,
    occurredAt: '2026-03-10T12:00:00.000Z',
    recurrenceInterval: 1,
    attachments: [],
    isReimbursable: false,
    isTaxDeductible: false,
    isExcludedFromReports: false,
    ...overrides,
  };
}

export function makeSnapshot(overrides: Partial<LedgerSnapshot> = {}): LedgerSnapshot {
  return { ...emptyLedgerSnapshot(), ...overrides };
}

/** Recursively freezes `value` so any mutation of an input throws. */
export function deepFreeze<T>(value: T): T {
  if (typeof value === 'object' && value !== null && !Object.isFrozen(value)) {
    Object.freeze(value);
    Object.values(value).forEach(deepFreeze);
  }
  return value;
}