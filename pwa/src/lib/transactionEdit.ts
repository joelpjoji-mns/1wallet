import { COUNTER_ACCOUNT_TYPES } from './ledgerSelectors.ts';
import type { Account, ExchangeRateRecord, Money, TransactionRecord } from './ledgerTypes.ts';
import { convertMinor, majorToMinor, minorUnitsForCurrency } from './money.ts';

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

/**
 * Pure validator/builder shared by `HistoryPage` and unit tests. Preserves
 * existing `baseAmount` when unchanged, recomputes `baseAmount` via synced FX
 * rates only when available, preserves `counterAccountId` for `transfer`,
 * `card_payment`, and `loan_repayment`, and updates/requires `counterAmount`
 * accurately across same-currency and cross-currency transfers.
 */
export function buildTransactionPatch({
  input,
  existing,
  accounts,
  exchangeRates,
  baseCurrency,
}: {
  input: TransactionEditInput;
  existing?: TransactionRecord;
  accounts: Account[];
  exchangeRates: ExchangeRateRecord[];
  baseCurrency: string;
}): TransactionPatchResult {
  const normalizedBase = (baseCurrency || 'USD').trim().toUpperCase();
  const accountById = new Map(accounts.map((a) => [a.id, a] as const));
  const account = accountById.get(input.accountId);
  const currency = (account?.currency ?? input.currency ?? normalizedBase).toUpperCase();

  const parsedAmount = majorToMinor(input.amountMajor, currency);
  if ('error' in parsedAmount) return { error: parsedAmount.error };
  const { amountMinor } = parsedAmount;
  if (input.type !== 'adjustment' && amountMinor < 0) {
    return { error: 'Amount cannot be negative for this transaction type.' };
  }

  const occurredMs = Date.parse(input.occurredAt);
  if (!input.occurredAt || Number.isNaN(occurredMs)) {
    return { error: 'Please enter a valid date and time.' };
  }

  const isCounterType = COUNTER_ACCOUNT_TYPES.has(input.type);
  const counterAccountId = isCounterType ? input.counterAccountId || null : null;
  if (isCounterType && counterAccountId && counterAccountId === input.accountId) {
    return { error: 'Source and destination accounts must be different.' };
  }
  const counterAccount = counterAccountId ? accountById.get(counterAccountId) : undefined;
  // Same rule as Flutter `_upsertTransaction`: a counter-type record must name
  // a destination, except legacy one-legged records that never had one.
  if (
    isCounterType &&
    !counterAccount &&
    (!existing || existing.type !== input.type || existing.counterAccountId)
  ) {
    return { error: 'Please select a destination account.' };
  }
  const amountChanged =
    !existing ||
    existing.amount.amountMinor !== amountMinor ||
    existing.amount.currency.toUpperCase() !== currency;

  let baseAmount: Money;
  let notice: string | null = null;
  if (existing && !amountChanged) {
    baseAmount = existing.baseAmount;
  } else if (currency === normalizedBase) {
    baseAmount = { amountMinor, currency };
  } else {
    const converted = convertMinor(amountMinor, currency, normalizedBase, exchangeRates, normalizedBase);
    if (converted !== null) {
      baseAmount = { amountMinor: converted, currency: normalizedBase };
    } else if (existing) {
      baseAmount = existing.baseAmount;
      notice = `Saved, but no ${currency}→${normalizedBase} FX rate was found to update the base-currency total.`;
    } else {
      baseAmount = { amountMinor, currency };
      notice = `Saved, but no ${currency}→${normalizedBase} FX rate was found to compute the base-currency amount.`;
    }
  }

  let counterAmount: Money | null = null;
  if (isCounterType) {
    const counterCurrency = (
      counterAccount?.currency ??
      existing?.counterAmount?.currency ??
      currency
    ).toUpperCase();
    if (counterCurrency === currency) {
      counterAmount = { amountMinor: Math.abs(amountMinor), currency: counterCurrency };
    } else if (input.counterAmountMajor.trim() !== '') {
      const parsedCounter = majorToMinor(input.counterAmountMajor, counterCurrency);
      if ('error' in parsedCounter) return { error: `Destination amount: ${parsedCounter.error}` };
      if (parsedCounter.amountMinor < 0) {
        return { error: 'Destination amount cannot be negative.' };
      }
      counterAmount = { amountMinor: parsedCounter.amountMinor, currency: counterCurrency };
    } else if (
      existing &&
      !amountChanged &&
      existing.counterAmount &&
      existing.counterAmount.currency.toUpperCase() === counterCurrency
    ) {
      counterAmount = existing.counterAmount;
    } else {
      return {
        error: `Please enter the destination amount (${counterCurrency}) for this cross-currency transaction.`,
      };
    }
  }

  let fxRate: number | null | undefined = existing?.fxRate;
  if (isCounterType && counterAmount && counterAmount.currency.toUpperCase() !== currency && amountMinor !== 0) {
    fxRate = Math.abs(counterAmount.amountMinor) / 10 ** minorUnitsForCurrency(counterAmount.currency) /
      (Math.abs(amountMinor) / 10 ** minorUnitsForCurrency(currency));
  } else if (!isCounterType || (counterAmount && counterAmount.currency.toUpperCase() === currency)) {
    fxRate = null;
  }

  return {
    patch: {
      type: input.type,
      status: input.status,
      accountId: input.accountId,
      counterAccountId,
      counterAmount,
      ...(fxRate !== undefined ? { fxRate } : {}),
      categoryId:
        input.type === 'transfer' ||
        input.type === 'card_payment' ||
        input.type === 'adjustment'
          ? null
          : input.categoryId || null,
      amount: { amountMinor, currency },
      baseAmount,
      occurredAt: new Date(occurredMs).toISOString(),
      name: input.name || null,
      notes: input.notes || null,
      recurrenceFrequency: input.recurrenceFrequency || null,
    },
    notice,
  };
}
