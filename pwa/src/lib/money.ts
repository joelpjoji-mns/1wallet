import type { ExchangeRateRecord, Money, TransactionRecord } from './ledgerTypes.ts';

const ZERO_DECIMAL_CURRENCIES = new Set([
  'JPY',
  'KRW',
  'VND',
  'CLP',
  'ISK',
  'PYG',
  'UGX',
  'RWF',
  'XAF',
  'XOF',
  'XPF',
  'DJF',
  'GNF',
  'KMF',
  'BIF',
  'VUV',
]);

const THREE_DECIMAL_CURRENCIES = new Set([
  'BHD',
  'KWD',
  'OMR',
  'TND',
  'IQD',
  'JOD',
  'LYD',
]);

/** Converts underscore locales (e.g. `en_US`) to BCP-47 tags (`en-US`). */
export function normalizeLocale(locale?: string | null): string {
  const trimmed = locale?.trim();
  return trimmed ? trimmed.replace(/_/g, '-') : 'en-US';
}

/** Number of fractional minor-unit digits for an ISO currency code (matches Flutter `minorUnits`). */
export function minorUnitsForCurrency(currency: string): number {
  const code = currency.trim().toUpperCase();
  if (ZERO_DECIMAL_CURRENCIES.has(code)) return 0;
  if (THREE_DECIMAL_CURRENCIES.has(code)) return 3;
  return 2;
}

/** Formats an integer minor-unit amount as a plain decimal string for form inputs. */
export function minorToMajorString(amountMinor: number, currency: string): string {
  if (!Number.isSafeInteger(amountMinor)) {
    throw new RangeError('Amount exceeds safe integer range.');
  }
  const decimals = minorUnitsForCurrency(currency);
  const digits = Math.abs(amountMinor).toString().padStart(decimals + 1, '0');
  const sign = amountMinor < 0 ? '-' : '';
  return decimals === 0
    ? `${sign}${digits}`
    : `${sign}${digits.slice(0, -decimals)}.${digits.slice(-decimals)}`;
}

/** HTML `<input type="number" step="...">` increment matching a currency's minor units. */
export function currencyInputStep(currency: string): string {
  const decimals = minorUnitsForCurrency(currency);
  if (decimals === 0) return '1';
  return (1 / 10 ** decimals).toFixed(decimals);
}

/** Strictly parses a major-unit decimal string into a safe integer minor-unit amount without floating-point drift. */
export function majorToMinor(
  majorInput: string,
  currency: string,
): { amountMinor: number } | { error: string } {
  let trimmed = majorInput.trim().replace(/\s+/g, '');
  if (!trimmed) return { error: 'Please enter an amount.' };
  const lastComma = trimmed.lastIndexOf(',');
  const lastDot = trimmed.lastIndexOf('.');
  if (lastComma !== -1 && lastDot !== -1) {
    if (lastComma > lastDot) {
      // European format: 1.234,56
      trimmed = trimmed.replace(/\./g, '').replace(',', '.');
    } else {
      // US/UK format: 1,234.56
      trimmed = trimmed.replace(/,/g, '');
    }
  } else if (lastComma !== -1) {
    const parts = trimmed.split(',');
    if (
      parts.length === 2 &&
      parts[1]!.length > 0 &&
      parts[1]!.length <= 2
    ) {
      trimmed = `${parts[0]}.${parts[1]}`;
    } else if (parts.length === 2 && parts[1]!.length === 3 && minorUnitsForCurrency(currency) === 3) {
      trimmed = `${parts[0]}.${parts[1]}`;
    } else {
      trimmed = trimmed.replace(/,/g, '');
    }
  }
  if (!/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(trimmed)) {
    return { error: 'Please enter a valid number.' };
  }
  const negative = trimmed.startsWith('-');
  const unsigned =
    trimmed.startsWith('-') || trimmed.startsWith('+') ? trimmed.slice(1) : trimmed;
  const dotIdx = unsigned.indexOf('.');
  const wholeRaw = dotIdx === -1 ? unsigned : unsigned.slice(0, dotIdx);
  const fracRaw = dotIdx === -1 ? '' : unsigned.slice(dotIdx + 1);
  const whole = wholeRaw.length === 0 ? '0' : wholeRaw;
  const decimals = minorUnitsForCurrency(currency);
  const padded = fracRaw.padEnd(decimals, '0').slice(0, decimals);
  let amount = BigInt(whole + padded);
  if (fracRaw.length > decimals && fracRaw.charCodeAt(decimals) >= 0x35) {
    amount += 1n;
  }
  if (amount > BigInt(Number.MAX_SAFE_INTEGER)) {
    return { error: 'Amount exceeds safe integer range.' };
  }
  const result = Number(amount);
  if (result === 0) return { amountMinor: 0 };
  return { amountMinor: negative ? -result : result };
}

/** Checks that a string is a 3-letter ISO currency code. */
export function isValidCurrencyCode(currency: string): boolean {
  return /^[A-Z]{3}$/.test(currency.trim().toUpperCase());
}

interface ParsedRateRecord {
  base: string;
  quote: string;
  rate: number;
  timestampMs: number;
  provider: string | null;
}

function parseRateField(value: unknown): number | null {
  if (typeof value === 'number') {
    return Number.isFinite(value) && value > 0 ? value : null;
  }
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (!trimmed) return null;
    const parsed = Number(trimmed);
    return Number.isFinite(parsed) && parsed > 0 ? parsed : null;
  }
  return null;
}

function parseRateDate(record: ExchangeRateRecord): number {
  const candidate = record.updatedAt ?? record.asOfDate;
  if (typeof candidate === 'string') {
    const parsed = Date.parse(candidate);
    if (!Number.isNaN(parsed)) return parsed;
  }
  if (typeof candidate === 'number' && Number.isFinite(candidate)) {
    return candidate;
  }
  if (candidate != null && typeof candidate === 'object') {
    const maybeTs = candidate as { toMillis?: () => number; toDate?: () => Date };
    if (typeof maybeTs.toMillis === 'function') {
      const ms = maybeTs.toMillis();
      if (Number.isFinite(ms)) return ms;
    }
    if (typeof maybeTs.toDate === 'function') {
      const d = maybeTs.toDate();
      if (d instanceof Date && !Number.isNaN(d.getTime())) return d.getTime();
    }
  }
  return Number.NEGATIVE_INFINITY;
}

function parseRateRecord(record: ExchangeRateRecord): ParsedRateRecord | null {
  if (record == null || typeof record !== 'object' || Array.isArray(record)) return null;
  const rawBase = record.base ?? record.baseCurrency ?? record.fromCurrency;
  const rawQuote = record.quote ?? record.quoteCurrency ?? record.toCurrency;
  if (typeof rawBase !== 'string' || typeof rawQuote !== 'string') return null;
  const base = rawBase.trim().toUpperCase();
  const quote = rawQuote.trim().toUpperCase();
  const rate = parseRateField(record.rate);
  if (!base || !quote || rate === null) return null;
  return {
    base,
    quote,
    rate,
    timestampMs: parseRateDate(record),
    provider: typeof record.provider === 'string' && record.provider.trim() ? record.provider : null,
  };
}

function latestPairRate(
  parsedRates: ParsedRateRecord[],
  base: string,
  quote: string,
): ParsedRateRecord | null {
  let best: ParsedRateRecord | null = null;
  for (const r of parsedRates) {
    if (r.base !== base || r.quote !== quote) continue;
    if (!best) {
      best = r;
      continue;
    }
    const rManual = r.provider == null;
    const bestManual = best.provider == null;
    if (rManual !== bestManual ? rManual : r.timestampMs > best.timestampMs) {
      best = r;
    }
  }
  return best;
}

function directOrInverseRate(
  parsedRates: ParsedRateRecord[],
  source: string,
  target: string,
): number | null {
  if (source === target) return 1;
  const direct = latestPairRate(parsedRates, source, target);
  const inverse = latestPairRate(parsedRates, target, source);
  if (direct && inverse) {
    // A rate the user typed (no provider) always beats a fetched one, like Flutter.
    const directManual = direct.provider == null;
    const inverseManual = inverse.provider == null;
    const useInverse =
      directManual !== inverseManual ? inverseManual : inverse.timestampMs > direct.timestampMs;
    const chosen = useInverse ? 1 / inverse.rate : direct.rate;
    return Number.isFinite(chosen) && chosen > 0 ? chosen : null;
  }
  if (direct) return direct.rate;
  if (inverse) {
    const inv = 1 / inverse.rate;
    return Number.isFinite(inv) && inv > 0 ? inv : null;
  }
  return null;
}

/** The parts of a transaction that record the rate it was booked at. */
export type RecordedRateSource = Pick<TransactionRecord, 'status' | 'occurredAt' | 'amount' | 'baseAmount'> &
  Partial<Pick<TransactionRecord, 'originalAmount' | 'counterAmount'>>;

/** Rates recorded on a wallet's transactions; see {@link recordedRates}. */
export interface RecordedRates {
  rate(from: string, to: string): number | null;
}

const UNPOSTED_STATUSES = new Set(['scheduled', 'paused', 'finished']);

/** The `from` → `to` rate implied by two amounts of the same value, or null. */
export function rateFromMoneyPair(left: Money, right: Money, from: string, to: string): number | null {
  if (left.amountMinor === 0 || right.amountMinor === 0) return null;
  const leftCurrency = left.currency.trim().toUpperCase();
  const rightCurrency = right.currency.trim().toUpperCase();
  const leftValue = Math.abs(left.amountMinor) / 10 ** minorUnitsForCurrency(leftCurrency);
  const rightValue = Math.abs(right.amountMinor) / 10 ** minorUnitsForCurrency(rightCurrency);
  if (leftCurrency === from && rightCurrency === to) return rightValue / leftValue;
  if (leftCurrency === to && rightCurrency === from) return leftValue / rightValue;
  return null;
}

/**
 * Flutter `_inferredRateBetween`: when no exchange rate is stored, a pair
 * converts at the rate recorded on the latest posted transaction that holds
 * both currencies. Build once per wallet version and pass it to
 * {@link convertMinor}; lookups are memoized.
 */
export function recordedRates(transactions: readonly RecordedRateSource[]): RecordedRates {
  let newestFirst: RecordedRateSource[] | null = null;
  const memo = new Map<string, number | null>();
  return {
    rate(from, to) {
      const source = from.trim().toUpperCase();
      const target = to.trim().toUpperCase();
      const key = `${source}|${target}`;
      if (memo.has(key)) return memo.get(key)!;
      newestFirst ??= transactions
        .filter((t) => !UNPOSTED_STATUSES.has(t.status))
        .map((t) => {
          const at = Date.parse(t.occurredAt);
          return { t, at: Number.isNaN(at) ? -Infinity : at };
        })
        .sort((a, b) => (b.at === a.at ? 0 : b.at - a.at))
        .map(({ t }) => t);
      let found: number | null = null;
      for (const t of newestFirst) {
        const rate =
          rateFromMoneyPair(t.amount, t.baseAmount, source, target) ??
          (t.originalAmount ? rateFromMoneyPair(t.originalAmount, t.amount, source, target) : null) ??
          (t.originalAmount ? rateFromMoneyPair(t.originalAmount, t.baseAmount, source, target) : null) ??
          (t.counterAmount ? rateFromMoneyPair(t.amount, t.counterAmount, source, target) : null);
        if (rate !== null && Number.isFinite(rate) && rate > 0) {
          found = rate;
          break;
        }
      }
      memo.set(key, found);
      return found;
    },
  };
}

/**
 * Resolves the latest usable exchange rate from `from` to `to`, checking
 * direct, inverse, and optional triangulation through `baseCurrency`, then
 * (like Flutter `rateBetween`) the rates recorded on transactions.
 */
export function getExchangeRateValue(
  from: string,
  to: string,
  rates: ExchangeRateRecord[],
  baseCurrency?: string,
  recorded?: RecordedRates,
): number | null {
  const source = from.trim().toUpperCase();
  const target = to.trim().toUpperCase();
  if (!source || !target) return null;
  if (source === target) return 1;

  const parsedRates: ParsedRateRecord[] = [];
  for (const record of rates) {
    const parsed = parseRateRecord(record);
    if (parsed) parsedRates.push(parsed);
  }

  const direct = directOrInverseRate(parsedRates, source, target);
  if (direct !== null) return direct;

  const leg = (a: string, b: string) => directOrInverseRate(parsedRates, a, b) ?? recorded?.rate(a, b) ?? null;
  const pivot = baseCurrency?.trim().toUpperCase();
  if (pivot && pivot !== source && pivot !== target) {
    const r1 = leg(source, pivot);
    const r2 = leg(pivot, target);
    if (r1 !== null && r2 !== null) {
      const combined = r1 * r2;
      if (Number.isFinite(combined) && combined > 0) return combined;
    }
  }
  return recorded?.rate(source, target) ?? null;
}

/**
 * Converts `amountMinor` in `from` currency into `to` currency using the
 * latest matching rate in `rates` (real synced exchange-rate records — no
 * invented figures), then the rates in `recorded`. Scales through major units
 * so 0/2/3-decimal pairs convert accurately. Returns `null` when no usable
 * rate exists so callers can fall back to grouping by currency instead of
 * fabricating a total.
 */
export function convertMinor(
  amountMinor: number,
  from: string,
  to: string,
  rates: ExchangeRateRecord[],
  baseCurrency?: string,
  recorded?: RecordedRates,
): number | null {
  const source = from.trim().toUpperCase();
  const target = to.trim().toUpperCase();
  if (source === target) return amountMinor;
  const rate = getExchangeRateValue(source, target, rates, baseCurrency, recorded);
  if (rate === null) return null;
  const sourceValue = amountMinor / 10 ** minorUnitsForCurrency(source);
  const rawConverted = sourceValue * rate * 10 ** minorUnitsForCurrency(target);
  const converted =
    (rawConverted < 0 ? -1 : 1) * Math.round(Math.abs(rawConverted));
  return Number.isSafeInteger(converted) ? (Object.is(converted, -0) ? 0 : converted) : null;
}

/** Formats an `{ amountMinor, currency }` value as localized currency text. */
export function formatMoney(money: Money | null | undefined, locale = 'en-US'): string {
  if (!money) return '—';
  const code = (money.currency || 'USD').trim().toUpperCase() || 'USD';
  const decimals = minorUnitsForCurrency(code);
  const value = money.amountMinor / 10 ** decimals;
  try {
    return new Intl.NumberFormat(normalizeLocale(locale), {
      style: 'currency',
      currency: code,
      currencyDisplay: 'narrowSymbol',
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals,
    }).format(value);
  } catch {
    const sign = money.amountMinor < 0 ? '-' : '';
    return `${sign}${(Math.abs(money.amountMinor) / 10 ** decimals).toFixed(decimals)} ${code}`;
  }
}

export function sumMoney(values: Money[], currency: string): number {
  const target = currency.trim().toUpperCase();
  return values
    .filter((m) => m.currency.trim().toUpperCase() === target)
    .reduce((acc, m) => acc + m.amountMinor, 0);
}

export function formatMinor(amountMinor: number, currency: string, locale = 'en-US'): string {
  return formatMoney({ amountMinor, currency }, locale);
}
