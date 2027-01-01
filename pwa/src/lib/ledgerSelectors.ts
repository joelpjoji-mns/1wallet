// Mirrors the balance/aggregation rules in lib/src/ledger/ledger_selectors.dart
// so the PWA computes exactly the same real balances the Flutter app shows —
// no fabricated numbers.

import type { Account, Category, ExchangeRateRecord, Money, TransactionRecord } from './ledgerTypes.ts';
import { convertMinor, formatMoney, recordedRates, type RecordedRates } from './money.ts';

export { formatMoney };

export const INCOME_TYPES = new Set([
  'income',
  'refund',
  'interest_in',
  'cashback',
  'borrowed',
  'investment_sell',
]);

export const EXPENSE_TYPES = new Set([
  'expense',
  'fee',
  'interest_out',
  'lent',
  'investment_buy',
  'loan_repayment',
]);

export const TRANSFER_TYPES = new Set(['transfer']);

export const CARD_PAYMENT_TYPE = 'card_payment';

export const COUNTER_ACCOUNT_TYPES = new Set(['transfer', 'card_payment', 'loan_repayment']);

export const INACTIVE_STATUSES = new Set(['scheduled', 'paused', 'void', 'finished']);

/** Matches Flutter `Account.countsInTotals`. */
export function shouldIncludeAccountInTotals(account: Account): boolean {
  return !account.isArchived && !account.isDeleted && account.includeInTotals;
}

/** Formats an ISO timestamp or date string as a local `yyyy-MM-dd` key. */
export function toLocalDateKey(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso.slice(0, 10);
  const pad = (n: number) => n.toString().padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/** Parses a `yyyy-MM-dd` date key in local time (avoiding UTC midnight shift). */
export function parseLocalDateKey(dateKey: string): Date {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateKey);
  if (!match) return new Date(dateKey);
  return new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
}

export function accountTypeLabel(type: string): string {
  return switchAccountType(type);
}

function switchAccountType(type: string): string {
  switch (type) {
    case 'bank':
      return 'Bank';
    case 'cash':
      return 'Cash';
    case 'card':
    case 'credit_card':
      return 'Credit card';
    case 'savings':
      return 'Savings';
    case 'investment':
    case 'investments':
      return 'Investments';
    case 'loan':
      return 'Loan';
    case 'overdraft':
      return 'Overdraft';
    case 'wallet':
    case 'digital_wallet':
      return 'Wallet';
    default:
      return type
        .replace(/_/g, ' ')
        .replace(/\b\w/g, (c) => c.toUpperCase());
  }
}

/** Cycle-safe root category lookup matching Flutter `rootCategoryFor`. */
export function rootCategoryFor(
  category: Category,
  categoryById: Map<string, Category>,
): Category {
  const seen = new Set<string>([category.id]);
  let current = category;
  while (current.parentId) {
    if (seen.has(current.parentId)) break;
    const parent = categoryById.get(current.parentId);
    if (!parent) break;
    seen.add(parent.id);
    current = parent;
  }
  return current;
}

/** Allocates an already-converted total without losing a minor unit to rounding. */
export function categoryAmounts(
  transaction: TransactionRecord,
  convertedTotal: number,
): { categoryId: string | null; amountMinor: number }[] | null {
  const raw = transaction.splits;
  if (raw === undefined || raw === null || (Array.isArray(raw) && raw.length === 0)) {
    return [{ categoryId: transaction.categoryId ?? null, amountMinor: convertedTotal }];
  }
  if (!Array.isArray(raw) || !Number.isSafeInteger(convertedTotal) ||
    !Number.isSafeInteger(transaction.amount.amountMinor)) return null;
  const lines: { categoryId: string; weight: bigint }[] = [];
  for (const value of raw) {
    const entry: unknown = value;
    if (typeof entry !== 'object' || entry === null ||
      !('categoryId' in entry) || !('amountMinor' in entry) ||
      typeof entry.categoryId !== 'string' || entry.categoryId.length === 0 ||
      typeof entry.amountMinor !== 'number' ||
      !Number.isSafeInteger(entry.amountMinor) || entry.amountMinor <= 0) return null;
    lines.push({ categoryId: entry.categoryId, weight: BigInt(entry.amountMinor) });
  }
  const sum = lines.reduce((total, line) => total + line.weight, 0n);
  if (sum !== BigInt(Math.abs(transaction.amount.amountMinor))) return null;
  const absolute = BigInt(Math.abs(convertedTotal));
  const sign = convertedTotal < 0 ? -1 : 1;
  const allocations = lines.map((line, index) => ({
    ...line, index, value: absolute * line.weight / sum, remainder: absolute * line.weight % sum,
  }));
  let remaining = absolute - allocations.reduce((total, line) => total + line.value, 0n);
  const ranked = [...allocations].sort((a, b) =>
    a.remainder === b.remainder ? a.index - b.index : a.remainder > b.remainder ? -1 : 1);
  for (const line of ranked) {
    if (remaining === 0n) break;
    line.value += 1n;
    remaining -= 1n;
  }
  return allocations.map((line) => ({
    categoryId: line.categoryId, amountMinor: line.value === 0n ? 0 : sign * Number(line.value),
  }));
}

export function isHiddenInterest(
  accountsById: Map<string, Account>,
  t: TransactionRecord,
): boolean {
  if (t.type !== 'interest_in' && t.type !== 'interest_out') return false;
  const account = accountsById.get(t.accountId);
  if (account?.type === 'loan' && (account.loanDetails?.hideInterestInLedger ?? true)) {
    return true;
  }
  const counter = t.counterAccountId ? accountsById.get(t.counterAccountId) : undefined;
  if (counter?.type === 'loan' && (counter.loanDetails?.hideInterestInLedger ?? true)) {
    return true;
  }
  return false;
}

export function transactionDisplayMeta(t: TransactionRecord): {
  sign: '+' | '-' | '';
  tone: 'income' | 'expense' | 'neutral';
  color: string;
} {
  if (INCOME_TYPES.has(t.type)) {
    return { sign: '+', tone: 'income', color: 'var(--positive, #8ED99F)' };
  }
  if (EXPENSE_TYPES.has(t.type)) {
    return { sign: '-', tone: 'expense', color: 'var(--negative, #FFB4AB)' };
  }
  if (t.type === 'adjustment') {
    if (t.amount.amountMinor > 0) return { sign: '+', tone: 'income', color: 'var(--positive, #8ED99F)' };
    if (t.amount.amountMinor < 0) return { sign: '-', tone: 'expense', color: 'var(--negative, #FFB4AB)' };
    return { sign: '', tone: 'neutral', color: 'var(--text-main)' };
  }
  return { sign: '', tone: 'neutral', color: 'var(--text-muted)' };
}

export function formatTransactionAmount(t: TransactionRecord, locale = 'en-US'): string {
  const { sign } = transactionDisplayMeta(t);
  return `${sign}${formatMoney({ amountMinor: Math.abs(t.amount.amountMinor), currency: t.amount.currency }, locale)}`;
}

export function sourceDelta(t: TransactionRecord): number {
  if (INCOME_TYPES.has(t.type)) return t.amount.amountMinor;
  if (EXPENSE_TYPES.has(t.type) || TRANSFER_TYPES.has(t.type) || t.type === CARD_PAYMENT_TYPE) {
    return -Math.abs(t.amount.amountMinor);
  }
  if (t.type === 'adjustment') return t.amount.amountMinor;
  return 0;
}

export function counterDelta(t: TransactionRecord): number {
  if (COUNTER_ACCOUNT_TYPES.has(t.type)) {
    const counterAmt = t.counterAmount ?? t.amount;
    if (counterAmt.amountMinor === 0 && t.amount.amountMinor !== 0) {
      if (t.counterAmount?.currency.toUpperCase() === t.amount.currency.toUpperCase()) {
        return Math.abs(t.amount.amountMinor);
      }
    }
    return Math.abs(counterAmt.amountMinor);
  }
  return 0;
}

function effectiveOpeningBalances(account: Account): Money[] {
  if (account.openingBalances && account.openingBalances.length > 0) {
    return account.openingBalances;
  }
  if (account.openingBalance.amountMinor !== 0) {
    return [account.openingBalance];
  }
  return [];
}

function cashSourceTransactionMoney(
  t: TransactionRecord,
  heldCurrencies: Set<string>,
): Money {
  const originalCurrency = t.originalAmount?.currency.toUpperCase();
  const amountCurrency = t.amount.currency.toUpperCase();
  const hasDistinctOriginal = originalCurrency != null && originalCurrency !== amountCurrency;
  if (!hasDistinctOriginal || !t.originalAmount) return t.amount;
  if (heldCurrencies.has(originalCurrency) || t.amount.amountMinor === 0) {
    return t.originalAmount;
  }
  return t.amount;
}

/** Per-currency pockets held in a cash account (matching Flutter `cashCurrencyBalancesForAccount`). */
export function cashCurrencyBalancesForAccount(
  account: Account,
  transactions: TransactionRecord[],
): Money[] {
  if (account.type !== 'cash') return [];
  const openings = effectiveOpeningBalances(account);
  const held = new Set<string>([
    account.currency.toUpperCase(),
    ...openings.map((o) => o.currency.toUpperCase()),
  ]);
  for (const t of transactions) {
    if (INACTIVE_STATUSES.has(t.status)) continue;
    if (COUNTER_ACCOUNT_TYPES.has(t.type) && t.counterAccountId === account.id) {
      held.add((t.counterAmount ?? t.amount).currency.toUpperCase());
    }
  }

  const byCurrency = new Map<string, number>();
  const add = (money: Money, direction: number) => {
    const code = money.currency.toUpperCase();
    byCurrency.set(code, (byCurrency.get(code) ?? 0) + money.amountMinor * direction);
  };

  for (const opening of openings) {
    const code = opening.currency.toUpperCase();
    if (!byCurrency.has(code)) byCurrency.set(code, 0);
    add(opening, 1);
  }

  for (const t of transactions) {
    if (INACTIVE_STATUSES.has(t.status)) continue;
    if (t.accountId === account.id) {
      const sourceMoney = cashSourceTransactionMoney(t, held);
      if (INCOME_TYPES.has(t.type) || t.type === 'adjustment') {
        add(sourceMoney, 1);
      } else if (
        EXPENSE_TYPES.has(t.type) ||
        TRANSFER_TYPES.has(t.type) ||
        t.type === CARD_PAYMENT_TYPE
      ) {
        add({ amountMinor: Math.abs(sourceMoney.amountMinor), currency: sourceMoney.currency }, -1);
      }
    }
    if (COUNTER_ACCOUNT_TYPES.has(t.type) && t.counterAccountId === account.id) {
      const dest = t.counterAmount ?? t.amount;
      add({ amountMinor: Math.abs(dest.amountMinor), currency: dest.currency }, 1);
    }
  }

  const openingCurrencies = new Set(openings.map((o) => o.currency.toUpperCase()));
  const accountCurrency = account.currency.toUpperCase();
  return [...byCurrency.entries()]
    .filter(([currency, amountMinor]) => amountMinor !== 0 || openingCurrencies.has(currency))
    .map(([currency, amountMinor]) => ({ amountMinor, currency }))
    .sort((a, b) => {
      const aHome = a.currency === accountCurrency;
      const bHome = b.currency === accountCurrency;
      if (aHome && !bHome) return -1;
      if (!aHome && bHome) return 1;
      return b.amountMinor - a.amountMinor;
    });
}

/**
 * Returns foreign-currency pockets for a cash account that could not be
 * converted into `account.currency` because no FX rate was available.
 */
export function unconvertedCashPockets(
  account: Account,
  transactions: TransactionRecord[],
  exchangeRates: ExchangeRateRecord[] = [],
  baseCurrency?: string,
): Money[] {
  if (account.type !== 'cash') return [];
  const target = account.currency.toUpperCase();
  const pockets = cashCurrencyBalancesForAccount(account, transactions);
  const recorded = recordedRates(transactions);
  return pockets.filter(
    (p) =>
      p.currency.toUpperCase() !== target &&
      p.amountMinor !== 0 &&
      convertMinor(p.amountMinor, p.currency, target, exchangeRates, baseCurrency, recorded) === null,
  );
}

/**
 * Current balance for every account, in the account's own currency. Like
 * Flutter, a foreign amount without a stored rate converts at the rate
 * recorded on the wallet's transactions instead of being left out.
 */
export function accountBalanceMap(
  accounts: Account[],
  transactions: TransactionRecord[],
  exchangeRates: ExchangeRateRecord[] = [],
  baseCurrency?: string,
): Map<string, Money> {
  const recorded = recordedRates(transactions);
  const balances = new Map<string, Money>();
  for (const account of accounts) {
    balances.set(account.id, {
      amountMinor: account.openingBalance.amountMinor,
      currency: account.currency,
    });
  }

  for (const t of transactions) {
    if (INACTIVE_STATUSES.has(t.status)) continue;

    const source = balances.get(t.accountId);
    if (source) {
      const rawDelta = sourceDelta(t);
      const srcCurr = t.amount.currency.toUpperCase();
      const targetCurr = source.currency.toUpperCase();
      const converted =
        srcCurr === targetCurr
          ? rawDelta
          : convertMinor(rawDelta, srcCurr, targetCurr, exchangeRates, baseCurrency, recorded);
      if (converted !== null) {
        balances.set(t.accountId, { ...source, amountMinor: source.amountMinor + converted });
      }
    }

    if (t.counterAccountId) {
      const counter = balances.get(t.counterAccountId);
      if (counter) {
        const rawCounterDelta = counterDelta(t);
        const dstCurr = (t.counterAmount ?? t.amount).currency.toUpperCase();
        const targetCurr = counter.currency.toUpperCase();
        const converted =
          dstCurr === targetCurr
            ? rawCounterDelta
            : convertMinor(rawCounterDelta, dstCurr, targetCurr, exchangeRates, baseCurrency, recorded);
        if (converted !== null) {
          balances.set(t.counterAccountId, {
            ...counter,
            amountMinor: counter.amountMinor + converted,
          });
        }
      }
    }
  }

  for (const account of accounts) {
    if (account.type === 'cash') {
      const pockets = cashCurrencyBalancesForAccount(account, transactions);
      let totalConvertedMinor = 0;
      for (const pocket of pockets) {
        const converted = convertMinor(
          pocket.amountMinor,
          pocket.currency,
          account.currency,
          exchangeRates,
          baseCurrency,
          recorded,
        );
        if (converted !== null) {
          totalConvertedMinor += converted;
        }
      }
      balances.set(account.id, {
        amountMinor: totalConvertedMinor,
        currency: account.currency,
      });
    }
  }

  return balances;
}

export function accountBalance(
  balances: Map<string, Money>,
  account: Account,
): Money {
  return balances.get(account.id) ?? {
    amountMinor: account.openingBalance.amountMinor,
    currency: account.currency,
  };
}

/**
 * Converts `money` into `targetCurrency` using synced FX rates, then the
 * transaction's stored `baseAmount` if it matches `targetCurrency`, then the
 * rates recorded on the wallet's transactions. Never invents a rate or mixes
 * raw minor units across currencies.
 */
export function convertForDisplayWithFallback(
  money: Money,
  targetCurrency: string,
  exchangeRates: ExchangeRateRecord[],
  baseCurrency?: string,
  txBaseAmount?: Money | null,
  recorded?: RecordedRates,
): number | null {
  const target = targetCurrency.trim().toUpperCase();
  const source = money.currency.trim().toUpperCase();
  if (source === target) return money.amountMinor;
  const converted = convertMinor(money.amountMinor, source, target, exchangeRates, baseCurrency);
  if (converted !== null) return converted;
  if (txBaseAmount && txBaseAmount.currency.trim().toUpperCase() === target) {
    return txBaseAmount.amountMinor;
  }
  return recorded ? convertMinor(money.amountMinor, source, target, exchangeRates, baseCurrency, recorded) : null;
}

export function transactionsForAccount(
  transactions: TransactionRecord[],
  accountId: string,
): TransactionRecord[] {
  return transactions.filter(
    (t) => t.accountId === accountId || t.counterAccountId === accountId,
  );
}

export function sortedTransactions(
  transactions: TransactionRecord[],
  { includeScheduled = true }: { includeScheduled?: boolean } = {},
): TransactionRecord[] {
  const items = transactions.filter(
    (t) => includeScheduled || (t.status !== 'scheduled' && t.status !== 'paused' && t.status !== 'finished'),
  );
  return [...items].sort((a, b) => Date.parse(b.occurredAt) - Date.parse(a.occurredAt));
}

export interface DailyCashflowBucket {
  incomeMinor: number;
  expenseMinor: number;
  currency: string;
  unconvertedCurrencies: string[];
}

/**
 * Net cashflow (income - expense, transfers excluded) per local date key (`yyyy-MM-dd`).
 * When `targetCurrency` is supplied, converts amounts via `exchangeRates` /
 * `tx.baseAmount` and records currencies lacking a rate in `unconvertedCurrencies`
 * instead of summing raw minor units across currencies.
 */
export function dailyCashflow(
  transactions: TransactionRecord[],
  exchangeRates: ExchangeRateRecord[] = [],
  targetCurrency?: string,
  baseCurrency?: string,
): Map<string, DailyCashflowBucket> {
  const normalizedTarget = targetCurrency?.trim().toUpperCase();
  const recorded = recordedRates(transactions);
  const byDate = new Map<string, DailyCashflowBucket>();
  for (const t of transactions) {
    if (
      INACTIVE_STATUSES.has(t.status) ||
      TRANSFER_TYPES.has(t.type) ||
      t.isExcludedFromReports
    ) {
      continue;
    }
    if (!INCOME_TYPES.has(t.type) && !EXPENSE_TYPES.has(t.type)) continue;
    const dateKey = toLocalDateKey(t.occurredAt);
    const bucket = byDate.get(dateKey) ?? {
      incomeMinor: 0,
      expenseMinor: 0,
      currency: normalizedTarget ?? t.amount.currency,
      unconvertedCurrencies: [],
    };
    const isIncome = INCOME_TYPES.has(t.type);
    const rawMinor = isIncome ? t.amount.amountMinor : Math.abs(t.amount.amountMinor);
    const rawBase = t.baseAmount
      ? {
          amountMinor: isIncome ? t.baseAmount.amountMinor : Math.abs(t.baseAmount.amountMinor),
          currency: t.baseAmount.currency,
        }
      : null;

    if (normalizedTarget) {
      const converted = convertForDisplayWithFallback(
        { amountMinor: rawMinor, currency: t.amount.currency },
        normalizedTarget,
        exchangeRates,
        baseCurrency,
        rawBase,
        recorded,
      );
      if (converted === null) {
        const code = t.amount.currency.toUpperCase();
        if (!bucket.unconvertedCurrencies.includes(code)) {
          bucket.unconvertedCurrencies.push(code);
        }
      } else if (isIncome) {
        bucket.incomeMinor += converted;
      } else {
        bucket.expenseMinor += converted;
      }
    } else if (isIncome) {
      bucket.incomeMinor += rawMinor;
    } else {
      bucket.expenseMinor += rawMinor;
    }
    byDate.set(dateKey, bucket);
  }
  return byDate;
}

export function isPastLoan(
  loan: Account,
  balances: Map<string, Money>,
): boolean {
  if (loan.isArchived || loan.isDeleted) return true;
  const remaining = accountBalance(balances, loan).amountMinor;
  const principalMinor = Math.abs(
    loan.loanDetails?.principal?.amountMinor ?? loan.openingBalance.amountMinor,
  );
  if (loan.loanDetails?.loanKind === 'lent') {
    return remaining <= 0 && principalMinor > 0;
  }
  if (remaining >= 0 && principalMinor > 0) {
    return true;
  }
  return false;
}

/**
 * Scheduled and paused recurring/future transactions occurring within `days`
 * days of `fromIso`, matching Flutter `scheduledTransactions` by excluding
 * plans tied to deleted accounts or paid-off/archived loans.
 */
export function upcomingTransactions(
  transactions: TransactionRecord[],
  fromIso: string,
  days: number,
  accounts: Account[] = [],
  exchangeRates: ExchangeRateRecord[] = [],
  baseCurrency?: string,
): TransactionRecord[] {
  const from = Date.parse(fromIso);
  if (Number.isNaN(from)) return [];
  const to = from + days * 86_400_000;
  const accountById = new Map(accounts.map((a) => [a.id, a] as const));
  const balances = accounts.length > 0
    ? accountBalanceMap(accounts, transactions, exchangeRates, baseCurrency)
    : null;

  return transactions
    .filter((t) => t.status === 'scheduled' || t.status === 'paused')
    .filter((t) => {
      if (accountById.get(t.accountId)?.isDeleted) return false;
      if (t.counterAccountId && accountById.get(t.counterAccountId)?.isDeleted) return false;
      if (balances) {
        const loan = t.type === 'loan_repayment' && t.counterAccountId
          ? accountById.get(t.counterAccountId)
          : t.type === 'transfer' &&
              accountById.get(t.accountId)?.loanDetails?.loanKind === 'lent'
            ? accountById.get(t.accountId)
            : undefined;
        if (loan && isPastLoan(loan, balances)) return false;
      }
      const time = Date.parse(t.occurredAt);
      return !Number.isNaN(time) && time >= from && time <= to;
    })
    .sort((a, b) => Date.parse(a.occurredAt) - Date.parse(b.occurredAt));
}
