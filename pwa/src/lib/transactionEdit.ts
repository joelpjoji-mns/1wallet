import { COUNTER_ACCOUNT_TYPES } from './ledgerSelectors.ts';
import type { Account, ExchangeRateRecord, Money, TransactionRecord } from './ledgerTypes.ts';
import {
  convertMinor,
  majorToMinor,
  minorToMajorString,
  rateFromMoneyPair,
  recordedRates,
} from './money.ts';

export interface TransactionEditInput {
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

export type TransactionPatchResult =
  | { error: string }
  | { patch: Partial<TransactionRecord>; notice: string | null };

function toDatetimeLocal(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  const pad = (n: number) => n.toString().padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

/** The edit form's starting value for `t`, or a blank expense for a new record. */
export function transactionToFormValue(
  t?: TransactionRecord,
  defaultAccountId = '',
  defaultCurrency = 'USD',
): TransactionEditInput {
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

/**
 * The currency of the form's amount. An edited record keeps the currency it
 * was recorded in while it stays on its account, so a JPY payment on a USD
 * account stays JPY; a new record, or one moved to another account, takes that
 * account's currency.
 */
export function transactionFormCurrency(
  value: Pick<TransactionEditInput, 'accountId' | 'currency'>,
  initial: Pick<TransactionEditInput, 'id' | 'accountId' | 'currency'> | null | undefined,
  account: Account | undefined,
  fallback = 'USD',
): string {
  if (initial?.id && initial.currency && value.accountId === initial.accountId) {
    return initial.currency.trim().toUpperCase();
  }
  return (account?.currency || value.currency || fallback).trim().toUpperCase();
}

function parsedMinor(major: string, currency: string): number | null {
  const parsed = majorToMinor(major, currency);
  return 'amountMinor' in parsed ? parsed.amountMinor : null;
}

/**
 * Pure validator/builder shared by `HistoryPage` and unit tests.
 *
 * When editing, the patch holds only the fields the user changed, found by
 * comparing `input` with `baseline` (the form as it was opened; by default
 * the form for `existing`). Every other field of the stored record — its
 * currency, exchange rates, date, links and fields this app does not know —
 * is left exactly as it is, even if another device changed it meanwhile.
 *
 * A changed amount recomputes `baseAmount` from a stored FX rate, or the rate
 * recorded on the wallet's transactions. A counter-type record (`transfer`,
 * `card_payment`, `loan_repayment`) recomputes its destination leg when the
 * type, accounts or amounts change, and requires an explicit destination
 * amount across currencies.
 */
export function buildTransactionPatch({
  input,
  existing,
  baseline,
  accounts,
  exchangeRates,
  baseCurrency,
  transactions,
}: {
  input: TransactionEditInput;
  existing?: TransactionRecord;
  baseline?: TransactionEditInput;
  accounts: Account[];
  exchangeRates: ExchangeRateRecord[];
  baseCurrency: string;
  /** The wallet's transactions, for their recorded exchange rates. */
  transactions?: readonly TransactionRecord[];
}): TransactionPatchResult {
  const normalizedBase = (baseCurrency || 'USD').trim().toUpperCase();
  const accountById = new Map(accounts.map((a) => [a.id, a] as const));
  const before = existing ? (baseline ?? transactionToFormValue(existing)) : null;
  const changed = (key: keyof TransactionEditInput) => before === null || input[key] !== before[key];
  const currency = transactionFormCurrency(input, before, accountById.get(input.accountId), normalizedBase);

  const parsedAmount = majorToMinor(input.amountMajor, currency);
  if ('error' in parsedAmount) return { error: parsedAmount.error };
  const { amountMinor } = parsedAmount;
  if (input.type !== 'adjustment' && amountMinor < 0) {
    return { error: 'Amount cannot be negative for this transaction type.' };
  }

  const patch: Partial<TransactionRecord> = {};
  if (changed('occurredAt')) {
    const occurredMs = Date.parse(input.occurredAt);
    if (!input.occurredAt || Number.isNaN(occurredMs)) {
      return { error: 'Please enter a valid date and time.' };
    }
    patch.occurredAt = new Date(occurredMs).toISOString();
  }

  const typeChanged = changed('type');
  if (typeChanged) patch.type = input.type;
  if (changed('status')) patch.status = input.status;
  if (changed('accountId')) patch.accountId = input.accountId;
  if (typeChanged || changed('categoryId')) {
    patch.categoryId =
      input.type === 'transfer' || input.type === 'card_payment' || input.type === 'adjustment'
        ? null
        : input.categoryId || null;
  }
  if (changed('name')) patch.name = input.name || null;
  if (changed('notes')) patch.notes = input.notes || null;
  if (changed('recurrenceFrequency')) patch.recurrenceFrequency = input.recurrenceFrequency || null;

  const amountChanged =
    before === null ||
    currency !== before.currency.trim().toUpperCase() ||
    parsedMinor(before.amountMajor, before.currency) !== amountMinor;
  if (
    existing &&
    Array.isArray(existing.splits) &&
    existing.splits.length > 0 &&
    (amountChanged || typeChanged || changed('accountId') || changed('categoryId'))
  ) {
    return { error: 'Edit split amounts and categories in the 1Wallet app. Notes and dates can still be edited here.' };
  }
  let notice: string | null = null;
  if (amountChanged) {
    patch.amount = { amountMinor, currency };
    const original = existing?.originalAmount;
    if (
      existing &&
      original &&
      original.currency.toUpperCase() !== existing.amount.currency.toUpperCase()
    ) {
      if (currency !== existing.amount.currency.toUpperCase() || existing.amount.amountMinor === 0) {
        return { error: 'Keep the recorded currency when correcting a foreign-currency payment.' };
      }
      const numerator = BigInt(original.amountMinor) * BigInt(amountMinor);
      const denominator = BigInt(existing.amount.amountMinor);
      const negative = (numerator < 0n) !== (denominator < 0n);
      const magnitude = numerator < 0n ? -numerator : numerator;
      const divisor = denominator < 0n ? -denominator : denominator;
      const scaled = Number((magnitude * 2n + divisor) / (divisor * 2n));
      if (!Number.isSafeInteger(scaled)) return { error: 'Amount exceeds safe integer range.' };
      patch.originalAmount = {
        amountMinor: negative && scaled !== 0 ? -scaled : scaled,
        currency: original.currency,
      };
      patch.originalFxRate = rateFromMoneyPair(patch.originalAmount, patch.amount, original.currency, currency);
    }
    const recorded = recordedRates(transactions ?? (existing ? [existing] : []));
    const converted =
      currency === normalizedBase
        ? amountMinor
        : convertMinor(amountMinor, currency, normalizedBase, exchangeRates, normalizedBase, recorded);
    if (converted !== null) {
      patch.baseAmount = { amountMinor: converted, currency: normalizedBase };
    } else if (existing) {
      notice = `Saved, but no ${currency}→${normalizedBase} FX rate was found to update the base-currency total.`;
    } else {
      patch.baseAmount = { amountMinor, currency };
      notice = `Saved, but no ${currency}→${normalizedBase} FX rate was found to compute the base-currency amount.`;
    }
  }

  if (COUNTER_ACCOUNT_TYPES.has(input.type)) {
    const counterChanged =
      before === null ||
      typeChanged ||
      amountChanged ||
      changed('accountId') ||
      changed('counterAccountId') ||
      changed('counterAmountMajor');
    if (counterChanged) {
      const leg = counterLeg({ input, existing, accountById, currency, amountMinor, amountChanged });
      if ('error' in leg) return leg;
      Object.assign(patch, leg.fields);
    }
  } else if (
    before === null ||
    changed('counterAccountId') ||
    (typeChanged && COUNTER_ACCOUNT_TYPES.has(before.type))
  ) {
    // Only a new record, a type that no longer moves money to a second
    // account, or an explicitly cleared link drops the destination. A linked
    // loan interest entry keeps its link and rate through other edits.
    patch.counterAccountId = null;
    patch.counterAmount = null;
    patch.fxRate = null;
  }

  return { patch, notice };
}

function counterLeg({
  input,
  existing,
  accountById,
  currency,
  amountMinor,
  amountChanged,
}: {
  input: TransactionEditInput;
  existing?: TransactionRecord;
  accountById: Map<string, Account>;
  currency: string;
  amountMinor: number;
  amountChanged: boolean;
}): { error: string } | { fields: Partial<TransactionRecord> } {
  const counterAccountId = input.counterAccountId || null;
  if (counterAccountId && counterAccountId === input.accountId) {
    return { error: 'Source and destination accounts must be different.' };
  }
  const counterAccount = counterAccountId ? accountById.get(counterAccountId) : undefined;
  // Same rule as Flutter `_upsertTransaction`: a counter-type record must name
  // a destination, except legacy one-legged records that never had one.
  const legacyOneLegged = existing && existing.type === input.type && !existing.counterAccountId;
  if (!counterAccount) {
    return counterAccountId || !legacyOneLegged
      ? { error: 'Please select a destination account.' }
      : { fields: {} };
  }

  const counterCurrency = counterAccount.currency.trim().toUpperCase();
  let counterAmount: Money;
  if (counterCurrency === currency) {
    counterAmount = { amountMinor: Math.abs(amountMinor), currency: counterCurrency };
  } else if (input.counterAmountMajor.trim() !== '') {
    const parsedCounter = majorToMinor(input.counterAmountMajor, counterCurrency);
    if ('error' in parsedCounter) return { error: `Destination amount: ${parsedCounter.error}` };
    if (parsedCounter.amountMinor < 0) {
      return { error: 'Destination amount cannot be negative.' };
    }
    if (parsedCounter.amountMinor === 0 && amountMinor !== 0) {
      return { error: 'Destination amount must be greater than zero.' };
    }
    counterAmount = { amountMinor: parsedCounter.amountMinor, currency: counterCurrency };
  } else if (
    existing &&
    !amountChanged &&
    existing.counterAmount &&
    existing.counterAmount.amountMinor > 0 &&
    existing.counterAmount.currency.toUpperCase() === counterCurrency
  ) {
    counterAmount = existing.counterAmount;
  } else {
    return {
      error: `Please enter the destination amount (${counterCurrency}) for this cross-currency transaction.`,
    };
  }

  const fields: Partial<TransactionRecord> = { counterAccountId: counterAccount.id, counterAmount };
  if (counterCurrency === currency) {
    fields.fxRate = null;
  } else {
    const rate = rateFromMoneyPair({ amountMinor, currency }, counterAmount, currency, counterCurrency);
    if (rate !== null) fields.fxRate = rate;
  }
  return { fields };
}
