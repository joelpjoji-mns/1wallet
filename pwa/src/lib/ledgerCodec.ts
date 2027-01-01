// JSON encode/decode helpers that mirror lib/src/data/ledger_codec.dart
// (specifically `_encodeCloudSnapshotData` / `_parseCloudRestoreData` and the
// per-model `*ToJson` / `*FromJson` functions) so the PWA can safely read and
// write the same GZip snapshot blob the Flutter app uses.
//
// Optional legacy fields are defensive: unexpected shapes fall back to defaults
// (matching the Dart helpers `_string`/`_int`/`_bool`/`_date`/...) instead of
// throwing, and any keys we don't explicitly model are preserved verbatim so
// round-tripping through the web app never silently destroys data written by
// a newer app version.

import {
  type Account,
  type AccountLoanDetails,
  type Category,
  DEFAULT_CURRENCY,
  type Extra,
  type LedgerPreferences,
  type LedgerSnapshot,
  type Money,
  type TransactionAttachment,
  type TransactionRecord,
  emptyLedgerSnapshot,
} from './ledgerTypes.ts';

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function str(value: unknown, fallback = ''): string {
  return typeof value === 'string' && value.trim().length > 0 ? value : fallback;
}

function currencyStr(value: unknown, fallback = DEFAULT_CURRENCY): string {
  return typeof value === 'string' && value.trim().length > 0
    ? value.trim().toUpperCase()
    : fallback.trim().toUpperCase();
}

function nullableStr(value: unknown): string | null {
  return typeof value === 'string' ? value : null;
}

function num_(value: unknown, fallback = 0): number {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (trimmed !== '') {
      const parsed = Number(trimmed);
      if (Number.isFinite(parsed)) return parsed;
    }
  }
  return fallback;
}

function int_(value: unknown, fallback = 0): number {
  return Math.round(num_(value, fallback));
}

function nullableNum(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (trimmed !== '') {
      const parsed = Number(trimmed);
      if (Number.isFinite(parsed)) return parsed;
    }
  }
  return null;
}

function nullableInt(value: unknown): number | null {
  const n = nullableNum(value);
  return n === null ? null : Math.round(n);
}

const HEX_COLOR_RE = /^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/;

function colorValue(value: unknown): number | string | null {
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (HEX_COLOR_RE.test(trimmed)) return trimmed;
    const parsed = nullableInt(trimmed);
    return parsed !== null && parsed >= 0 ? parsed : null;
  }
  if (typeof value === 'number' && Number.isFinite(value) && value >= 0) {
    return Math.round(value);
  }
  return null;
}

function bool_(value: unknown, fallback = false): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

function strList(value: unknown, fallback: string[] = []): string[] {
  if (Array.isArray(value)) return value.filter((v): v is string => typeof v === 'string');
  return fallback;
}

function numList(value: unknown): number[] | null {
  if (!Array.isArray(value)) return null;
  return value
    .filter((v): v is number => typeof v === 'number' && Number.isFinite(v))
    .map((v) => Math.round(v));
}

const DANGEROUS_KEYS = new Set(['__proto__', 'constructor', 'prototype']);

function stringMap(value: unknown, fallback: Record<string, string> = {}): Record<string, string> {
  if (!isPlainObject(value)) return fallback;
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(value)) {
    if (DANGEROUS_KEYS.has(k)) continue;
    if (typeof v === 'string') out[k] = v;
  }
  return out;
}

function isoDate(value: unknown, fallback?: string): string {
  if (typeof value === 'string') {
    if (/^\d{4}-\d{2}-\d{2}$/.test(value) && !Number.isNaN(Date.parse(value))) {
      return `${value}T00:00:00.000`;
    }
    // Flutter's zone-less local times stay verbatim so they never shift.
    if (/^\d{4}-\d{2}-\d{2}T[\d:.]+$/.test(value) && !Number.isNaN(Date.parse(value))) {
      return value;
    }
    const parsed = Date.parse(value);
    if (!Number.isNaN(parsed)) return new Date(parsed).toISOString();
  }
  if (typeof value === 'number') {
    // Firestore Timestamp-like millis, defensive.
    const parsed = new Date(value);
    if (!Number.isNaN(parsed.getTime())) return parsed.toISOString();
  }
  // Firestore `Timestamp` instances (duck-typed, not imported here to keep
  // this module Firestore-independent) show up when decoding documents read
  // directly from Firestore collections rather than our own JSON blob — e.g.
  // the legacy per-document restore fallback in `walletSync.ts`.
  if (value != null && typeof value === 'object') {
    const maybeTimestamp = value as { toDate?: () => Date; toMillis?: () => number };
    if (typeof maybeTimestamp.toDate === 'function') {
      const date = maybeTimestamp.toDate();
      if (date instanceof Date && !Number.isNaN(date.getTime())) return date.toISOString();
    }
    if (typeof maybeTimestamp.toMillis === 'function') {
      const date = new Date(maybeTimestamp.toMillis());
      if (!Number.isNaN(date.getTime())) return date.toISOString();
    }
  }
  return fallback ?? new Date(0).toISOString();
}

const DANGEROUS_EXTRA_KEYS = new Set(['__proto__', 'constructor', 'prototype']);

/** Splits an object into (knownKeys extracted by caller) + everything else. */
function extraKeys(source: Record<string, unknown>, known: string[]): Extra {
  const extra: Extra = {};
  for (const [k, v] of Object.entries(source)) {
    if (!known.includes(k) && !DANGEROUS_EXTRA_KEYS.has(k)) extra[k] = v;
  }
  return extra;
}

function generatedId(prefix: string): string {
  if (typeof globalThis.crypto !== 'undefined' && typeof globalThis.crypto.randomUUID === 'function') {
    return `${prefix}_${globalThis.crypto.randomUUID()}`;
  }
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 10)}`;
}

// ---------------------------------------------------------------------------
// Money
// ---------------------------------------------------------------------------

export function moneyToJson(money: Money): Record<string, unknown> {
  return { amountMinor: money.amountMinor, currency: money.currency };
}

export function moneyFromJson(value: unknown, fallback?: Money): Money {
  if (value == null && fallback) return { ...fallback };
  if (!isPlainObject(value)) throw new Error('Money must be an object.');
  const json = value;
  const raw = json.amountMinor;
  const minor = raw == null && fallback ? fallback.amountMinor
    : typeof raw === 'string' && /^-?\d+$/.test(raw) ? Number(raw) : raw;
  if (typeof minor !== 'number' || !Number.isSafeInteger(minor)) {
    throw new Error('Money.amountMinor must be a safe integer.');
  }
  if (json.currency != null && (typeof json.currency !== 'string' || !json.currency.trim())) {
    throw new Error('Money.currency must be a non-empty string.');
  }
  return {
    amountMinor: minor,
    currency: currencyStr(json.currency, fallback?.currency ?? DEFAULT_CURRENCY),
  };
}

// ---------------------------------------------------------------------------
// Account
// ---------------------------------------------------------------------------

const LOAN_DETAILS_KEYS = [
  'loanKind', 'principal', 'repaymentAmount', 'interestRatePercent',
  'repaymentCount', 'repaymentStartsOn', 'repaymentSourceAccountId',
  'recurrenceFrequency', 'recurrenceInterval', 'recurrenceDaysOfWeek',
  'recurrenceDaysOfMonth', 'recurrenceEndDate', 'recurrenceLimit',
  'hideInterestInLedger',
];

function loanDetailsToJson(details: AccountLoanDetails): Record<string, unknown> {
  const extra = extraKeys(details, LOAN_DETAILS_KEYS);
  return {
    ...extra,
    loanKind: details.loanKind ?? null,
    principal: details.principal ? moneyToJson(details.principal) : null,
    repaymentAmount: details.repaymentAmount ? moneyToJson(details.repaymentAmount) : null,
    interestRatePercent: details.interestRatePercent ?? null,
    repaymentCount: details.repaymentCount ?? null,
    repaymentStartsOn: details.repaymentStartsOn ?? null,
    repaymentSourceAccountId: details.repaymentSourceAccountId ?? null,
    recurrenceFrequency: details.recurrenceFrequency ?? 'monthly',
    recurrenceInterval: details.recurrenceInterval ?? 1,
    recurrenceDaysOfWeek: details.recurrenceDaysOfWeek ?? null,
    recurrenceDaysOfMonth: details.recurrenceDaysOfMonth ?? null,
    recurrenceEndDate: details.recurrenceEndDate ?? null,
    recurrenceLimit: details.recurrenceLimit ?? null,
    hideInterestInLedger: details.hideInterestInLedger ?? true,
  };
}

function loanDetailsFromJson(value: unknown, currency: string): AccountLoanDetails | null {
  if (!isPlainObject(value)) return null;
  if (Object.keys(value).length === 0) return null;
  const fallbackMoney: Money = { amountMinor: 0, currency };
  return {
    ...extraKeys(value, LOAN_DETAILS_KEYS),
    loanKind: nullableStr(value.loanKind),
    principal: value.principal == null ? null : moneyFromJson(value.principal, fallbackMoney),
    repaymentAmount:
      value.repaymentAmount == null ? null : moneyFromJson(value.repaymentAmount, fallbackMoney),
    interestRatePercent: nullableNum(value.interestRatePercent),
    repaymentCount: nullableInt(value.repaymentCount),
    repaymentStartsOn: value.repaymentStartsOn == null ? null : isoDate(value.repaymentStartsOn),
    repaymentSourceAccountId: nullableStr(value.repaymentSourceAccountId),
    recurrenceFrequency: str(value.recurrenceFrequency, 'monthly'),
    recurrenceInterval: Math.max(1, int_(value.recurrenceInterval, 1)),
    recurrenceDaysOfWeek: numList(value.recurrenceDaysOfWeek),
    recurrenceDaysOfMonth: numList(value.recurrenceDaysOfMonth),
    recurrenceEndDate: value.recurrenceEndDate == null ? null : isoDate(value.recurrenceEndDate),
    recurrenceLimit: nullableInt(value.recurrenceLimit),
    hideInterestInLedger: bool_(value.hideInterestInLedger, true),
  };
}

const ACCOUNT_KEYS = [
  'id', 'name', 'type', 'currency', 'openingBalance', 'openingBalances', 'color', 'institution',
  'groupName', 'loanDetails', 'encryptedDetails', 'cardLast4', 'accountLast4',
  'includeInTotals', 'includeInReports', 'includeInNetWorth', 'showOnHome',
  'isArchived', 'sortOrder', 'creditLimit',
];

export function accountToJson(account: Account): Record<string, unknown> {
  const extra = extraKeys(account, ACCOUNT_KEYS);
  return {
    ...extra,
    id: account.id,
    name: account.name,
    type: account.type,
    currency: account.currency,
    openingBalance: moneyToJson(account.openingBalance),
    ...(account.openingBalances !== undefined
      ? { openingBalances: account.openingBalances.map(moneyToJson) }
      : {}),
    color: account.color ?? null,
    institution: account.institution ?? null,
    groupName: account.groupName ?? null,
    loanDetails: account.loanDetails ? loanDetailsToJson(account.loanDetails) : null,
    // Opaque device-encrypted blob: never inspect or mutate, only round-trip.
    encryptedDetails: account.encryptedDetails ?? null,
    cardLast4: account.cardLast4 ?? null,
    accountLast4: account.accountLast4 ?? null,
    includeInTotals: account.includeInTotals,
    includeInReports: account.includeInReports,
    includeInNetWorth: account.includeInNetWorth,
    showOnHome: account.showOnHome,
    isArchived: account.isArchived,
    sortOrder: account.sortOrder,
    ...(account.creditLimit !== undefined
      ? { creditLimit: account.creditLimit ? moneyToJson(account.creditLimit) : null }
      : {}),
  };
}

export function accountFromJson(json: unknown): Account {
  const value = isPlainObject(json) ? json : {};
  const currency = currencyStr(value.currency, DEFAULT_CURRENCY);
  const encryptedDetailsRaw = value.encryptedDetails;
  const openingBalances = Array.isArray(value.openingBalances)
    ? value.openingBalances
        .filter(isPlainObject)
        .map((m) => moneyFromJson(m, { amountMinor: 0, currency }))
    : undefined;
  return {
    ...extraKeys(value, ACCOUNT_KEYS),
    id: str(value.id, generatedId('acc')),
    name: str(value.name, 'Account'),
    type: str(value.type, 'bank'),
    currency,
    openingBalance: moneyFromJson(value.openingBalance, { amountMinor: 0, currency }),
    ...(openingBalances !== undefined ? { openingBalances } : {}),
    color: colorValue(value.color),
    institution: nullableStr(value.institution),
    groupName: nullableStr(value.groupName),
    cardLast4: nullableStr(value.cardLast4),
    accountLast4: nullableStr(value.accountLast4),
    loanDetails: loanDetailsFromJson(value.loanDetails, currency),
    encryptedDetails: isPlainObject(encryptedDetailsRaw)
      ? (Object.fromEntries(
          Object.entries(encryptedDetailsRaw).filter(([, v]) => typeof v === 'string'),
        ) as Record<string, string>)
      : null,
    includeInTotals: bool_(value.includeInTotals, true),
    includeInReports: bool_(value.includeInReports, true),
    includeInNetWorth: bool_(value.includeInNetWorth, true),
    showOnHome: bool_(value.showOnHome, true),
    isArchived: bool_(value.isArchived, false),
    sortOrder: int_(value.sortOrder, 0),
    creditLimit:
      value.creditLimit == null
        ? null
        : moneyFromJson(value.creditLimit, { amountMinor: 0, currency }),
  };
}

// ---------------------------------------------------------------------------
// Category
// ---------------------------------------------------------------------------

const CATEGORY_KEYS = ['id', 'name', 'kind', 'color', 'parentId', 'isArchived', 'sortOrder'];

export function categoryToJson(category: Category): Record<string, unknown> {
  return {
    ...extraKeys(category, CATEGORY_KEYS),
    id: category.id,
    name: category.name,
    kind: category.kind,
    color: category.color ?? null,
    parentId: category.parentId ?? null,
    isArchived: category.isArchived,
    sortOrder: category.sortOrder,
  };
}

export function categoryFromJson(json: unknown): Category {
  const value = isPlainObject(json) ? json : {};
  return {
    ...extraKeys(value, CATEGORY_KEYS),
    id: str(value.id, generatedId('cat')),
    name: str(value.name, 'Category'),
    kind: str(value.kind, 'expense'),
    color: colorValue(value.color),
    parentId: nullableStr(value.parentId),
    isArchived: bool_(value.isArchived, false),
    sortOrder: int_(value.sortOrder, 0),
  };
}

// ---------------------------------------------------------------------------
// Transaction
// ---------------------------------------------------------------------------

const ATTACHMENT_KEYS = ['id', 'source', 'name', 'uri', 'mimeType'];

function attachmentToJson(a: TransactionAttachment): Record<string, unknown> {
  return {
    ...extraKeys(a, ATTACHMENT_KEYS),
    id: a.id,
    source: a.source,
    name: a.name,
    uri: a.uri,
    mimeType: a.mimeType ?? null,
  };
}

function attachmentFromJson(json: unknown): TransactionAttachment {
  const value = isPlainObject(json) ? json : {};
  return {
    ...extraKeys(value, ATTACHMENT_KEYS),
    id: str(value.id, generatedId('att')),
    source: str(value.source, 'file'),
    name: str(value.name, 'Attachment'),
    uri: str(value.uri),
    mimeType: nullableStr(value.mimeType),
  };
}

const TRANSACTION_KEYS = [
  'id', 'type', 'status', 'source', 'accountId', 'counterAccountId', 'amount',
  'baseAmount', 'counterAmount', 'originalAmount', 'fxRate', 'originalFxRate',
  'categoryId', 'occurredAt', 'locationLabel', 'paymentMethod', 'name',
  'notes', 'importBatchId', 'recurrenceFrequency', 'recurrenceInterval',
  'recurrenceDaysOfWeek', 'recurrenceDaysOfMonth', 'recurrenceEndDate',
  'recurrenceLimit', 'attachments', 'tags', 'isReimbursable', 'isTaxDeductible',
  'isExcludedFromReports', 'sourceConfidence', 'externalRef',
  'originalTransactionId', 'postMode',
];

export function transactionToJson(t: TransactionRecord): Record<string, unknown> {
  return {
    ...extraKeys(t, TRANSACTION_KEYS),
    id: t.id,
    type: t.type,
    status: t.status,
    source: t.source,
    accountId: t.accountId,
    counterAccountId: t.counterAccountId ?? null,
    amount: moneyToJson(t.amount),
    baseAmount: moneyToJson(t.baseAmount),
    counterAmount: t.counterAmount ? moneyToJson(t.counterAmount) : null,
    originalAmount: t.originalAmount ? moneyToJson(t.originalAmount) : null,
    fxRate: t.fxRate ?? null,
    originalFxRate: t.originalFxRate ?? null,
    categoryId: t.categoryId ?? null,
    occurredAt: t.occurredAt,
    locationLabel: t.locationLabel ?? null,
    paymentMethod: t.paymentMethod ?? null,
    name: t.name ?? null,
    notes: t.notes ?? null,
    importBatchId: t.importBatchId ?? null,
    recurrenceFrequency: t.recurrenceFrequency ?? null,
    recurrenceInterval: t.recurrenceInterval,
    recurrenceDaysOfWeek: t.recurrenceDaysOfWeek ?? null,
    recurrenceDaysOfMonth: t.recurrenceDaysOfMonth ?? null,
    recurrenceEndDate: t.recurrenceEndDate ?? null,
    recurrenceLimit: t.recurrenceLimit ?? null,
    attachments: t.attachments.map(attachmentToJson),
    ...(t.tags !== undefined ? { tags: t.tags } : {}),
    isReimbursable: t.isReimbursable,
    isTaxDeductible: t.isTaxDeductible,
    isExcludedFromReports: t.isExcludedFromReports,
    sourceConfidence: t.sourceConfidence ?? null,
    externalRef: t.externalRef ?? null,
    originalTransactionId: t.originalTransactionId ?? null,
    postMode: t.postMode ?? null,
  };
}

export function transactionFromJson(json: unknown): TransactionRecord {
  const value = isPlainObject(json) ? json : {};
  const amount = moneyFromJson(value.amount);
  return {
    ...extraKeys(value, TRANSACTION_KEYS),
    id: str(value.id, generatedId('tx')),
    type: str(value.type, 'expense'),
    status: str(value.status, 'cleared'),
    source: str(value.source, 'manual'),
    accountId: str(value.accountId, ''),
    counterAccountId: nullableStr(value.counterAccountId),
    amount,
    baseAmount: moneyFromJson(value.baseAmount, amount),
    counterAmount: value.counterAmount == null ? null : moneyFromJson(value.counterAmount, amount),
    originalAmount:
      value.originalAmount == null ? null : moneyFromJson(value.originalAmount, amount),
    fxRate: nullableNum(value.fxRate),
    originalFxRate: nullableNum(value.originalFxRate),
    categoryId: nullableStr(value.categoryId),
    occurredAt: isoDate(value.occurredAt),
    locationLabel: nullableStr(value.locationLabel),
    paymentMethod: nullableStr(value.paymentMethod),
    name: nullableStr(value.name),
    notes: nullableStr(value.notes),
    importBatchId: nullableStr(value.importBatchId),
    recurrenceFrequency: nullableStr(value.recurrenceFrequency),
    recurrenceInterval: Math.max(1, int_(value.recurrenceInterval, 1)),
    recurrenceDaysOfWeek: numList(value.recurrenceDaysOfWeek),
    recurrenceDaysOfMonth: numList(value.recurrenceDaysOfMonth),
    recurrenceEndDate: value.recurrenceEndDate == null ? null : isoDate(value.recurrenceEndDate),
    recurrenceLimit: nullableInt(value.recurrenceLimit),
    attachments: Array.isArray(value.attachments) ? value.attachments.map(attachmentFromJson) : [],
    ...(Array.isArray(value.tags) ? { tags: strList(value.tags) } : {}),
    isReimbursable: bool_(value.isReimbursable, false),
    isTaxDeductible: bool_(value.isTaxDeductible, false),
    isExcludedFromReports: bool_(value.isExcludedFromReports, false),
    sourceConfidence: nullableNum(value.sourceConfidence),
    externalRef: nullableStr(value.externalRef),
    originalTransactionId: nullableStr(value.originalTransactionId),
    postMode: nullableStr(value.postMode),
  };
}

// ---------------------------------------------------------------------------
// Preferences (kept mostly opaque; the PWA reads a handful of fields today)
// ---------------------------------------------------------------------------

const HOME_WIDGETS_KNOWN_KEYS = ['order', 'hidden', 'sizes', 'filters'];

const PREFERENCES_KEYS = [
  'baseCurrency', 'displayCurrency', 'enabledCurrencies', 'locale',
  'startDayOfMonth', 'homeWidgetOrder', 'homeWidgetHidden', 'homeWidgetSizes',
  'homeWidgetFilters', 'homeWidgets', 'futureGenerationRules',
  'hideSkippedInHistory', 'showExcludedAccounts', 'showArchivedAccounts',
];

export function preferencesToJson(p: LedgerPreferences): Record<string, unknown> {
  return {
    ...extraKeys(p, PREFERENCES_KEYS),
    baseCurrency: p.baseCurrency,
    displayCurrency: p.displayCurrency,
    enabledCurrencies: p.enabledCurrencies,
    locale: p.locale,
    startDayOfMonth: p.startDayOfMonth,
    homeWidgetOrder: p.homeWidgetOrder,
    homeWidgetHidden: p.homeWidgetHidden,
    homeWidgetSizes: p.homeWidgetSizes,
    homeWidgetFilters: p.homeWidgetFilters,
    homeWidgets: {
      ...(p.homeWidgets ? extraKeys(p.homeWidgets, HOME_WIDGETS_KNOWN_KEYS) : {}),
      order: p.homeWidgetOrder,
      hidden: p.homeWidgetHidden,
      sizes: p.homeWidgetSizes,
      filters: p.homeWidgetFilters,
    },
    ...(p.futureGenerationRules ? { futureGenerationRules: p.futureGenerationRules } : {}),
    hideSkippedInHistory: p.hideSkippedInHistory,
    ...(p.showExcludedAccounts !== undefined
      ? { showExcludedAccounts: p.showExcludedAccounts }
      : {}),
    ...(p.showArchivedAccounts !== undefined
      ? { showArchivedAccounts: p.showArchivedAccounts }
      : {}),
  };
}

export function preferencesFromJson(json: unknown): LedgerPreferences {
  const value = isPlainObject(json) ? json : {};
  const homeWidgetsRaw = isPlainObject(value.homeWidgets) ? value.homeWidgets : {};
  const homeWidgetsExtra = extraKeys(homeWidgetsRaw, HOME_WIDGETS_KNOWN_KEYS);
  const enabledRaw = strList(value.enabledCurrencies, [DEFAULT_CURRENCY])
    .map((c) => c.trim().toUpperCase())
    .filter((c) => c.length > 0);
  return {
    ...extraKeys(value, PREFERENCES_KEYS),
    baseCurrency: currencyStr(value.baseCurrency, DEFAULT_CURRENCY),
    displayCurrency: currencyStr(value.displayCurrency, DEFAULT_CURRENCY),
    enabledCurrencies: enabledRaw.length > 0 ? enabledRaw : [DEFAULT_CURRENCY],
    locale: str(value.locale, 'en_US'),
    startDayOfMonth: int_(value.startDayOfMonth, 1),
    homeWidgetOrder: Array.isArray(value.homeWidgetOrder)
      ? strList(value.homeWidgetOrder)
      : strList(homeWidgetsRaw.order),
    homeWidgetHidden: Array.isArray(value.homeWidgetHidden)
      ? strList(value.homeWidgetHidden)
      : strList(homeWidgetsRaw.hidden),
    homeWidgetSizes: isPlainObject(value.homeWidgetSizes)
      ? stringMap(value.homeWidgetSizes)
      : stringMap(homeWidgetsRaw.sizes),
    homeWidgetFilters: isPlainObject(value.homeWidgetFilters)
      ? stringMap(value.homeWidgetFilters)
      : stringMap(homeWidgetsRaw.filters),
    ...(Object.keys(homeWidgetsExtra).length > 0 ? { homeWidgets: homeWidgetsExtra } : {}),
    futureGenerationRules: Array.isArray(value.futureGenerationRules)
      ? value.futureGenerationRules.filter(isPlainObject)
      : undefined,
    hideSkippedInHistory: bool_(value.hideSkippedInHistory, false),
    showExcludedAccounts: bool_(value.showExcludedAccounts, true),
    showArchivedAccounts: bool_(value.showArchivedAccounts, false),
  };
}

// ---------------------------------------------------------------------------
// Whole-snapshot encode/decode — mirrors `_encodeCloudSnapshotData` /
// `_parseCloudRestoreData` in cloud_sync_controller.dart exactly.
// ---------------------------------------------------------------------------

const ROOT_KEYS = [
  'syncSettings', 'preferences', 'accounts', 'categories',
  'transactions', 'captureCandidates', 'importBatches', 'exchangeRates',
];

export function encodeSnapshot(snapshot: LedgerSnapshot): Record<string, unknown> {
  return {
    ...(snapshot.extraRootKeys ?? {}),
    syncSettings: snapshot.syncSettings,
    preferences: preferencesToJson(snapshot.preferences),
    accounts: snapshot.accounts.map(accountToJson),
    categories: snapshot.categories.map(categoryToJson),
    transactions: snapshot.transactions.map(transactionToJson),
    captureCandidates: snapshot.captureCandidates,
    importBatches: snapshot.importBatches,
    exchangeRates: snapshot.exchangeRates,
  };
}

export function decodeSnapshot(json: unknown): LedgerSnapshot {
  const value = isPlainObject(json) ? json : {};
  const empty = emptyLedgerSnapshot();
  const extraRootKeys = extraKeys(value, ROOT_KEYS);
  return {
    syncSettings: isPlainObject(value.syncSettings) ? (value.syncSettings as Extra) : null,
    preferences: value.preferences !== undefined
      ? preferencesFromJson(value.preferences)
      : empty.preferences,
    accounts: Array.isArray(value.accounts) ? value.accounts.map(accountFromJson) : [],
    categories: Array.isArray(value.categories) ? value.categories.map(categoryFromJson) : [],
    transactions: Array.isArray(value.transactions)
      ? value.transactions.map(transactionFromJson)
      : [],
    captureCandidates: Array.isArray(value.captureCandidates)
      ? (value.captureCandidates as Extra[])
      : [],
    importBatches: Array.isArray(value.importBatches) ? (value.importBatches as Extra[]) : [],
    exchangeRates: Array.isArray(value.exchangeRates) ? (value.exchangeRates as Extra[]) : [],
    ...(Object.keys(extraRootKeys).length > 0 ? { extraRootKeys } : {}),
  };
}

const DEFAULT_CATEGORY_IDS = new Set([
  'cat-allowance',
  'cat-bank-fees',
  'cat-bills',
  'cat-bonus',
  'cat-books',
  'cat-borrowing',
  'cat-breakfast',
  'cat-bus-coach',
  'cat-business-income',
  'cat-capital-gains',
  'cat-car-wash',
  'cat-cashback',
  'cat-charges',
  'cat-charity',
  'cat-children',
  'cat-cleaning',
  'cat-clothing',
  'cat-cloud-software',
  'cat-coffee-cafes',
  'cat-community',
  'cat-concerts',
  'cat-credit-card-payment',
  'cat-crypto',
  'cat-debt',
  'cat-dental-vision',
  'cat-dining',
  'cat-dinner',
  'cat-doctor',
  'cat-education',
  'cat-electricity',
  'cat-electronics',
  'cat-emergency-fund',
  'cat-emi',
  'cat-entertainment',
  'cat-family',
  'cat-family-support',
  'cat-fastag-tolls',
  'cat-ferry',
  'cat-fines',
  'cat-fitness',
  'cat-flights',
  'cat-food',
  'cat-food-delivery',
  'cat-footwear',
  'cat-freelance',
  'cat-fuel',
  'cat-furniture',
  'cat-gaming',
  'cat-gardening',
  'cat-gas',
  'cat-gifts',
  'cat-gifts-received',
  'cat-government-fees',
  'cat-grants',
  'cat-grocery',
  'cat-haircut-barber',
  'cat-hardware',
  'cat-health',
  'cat-hoa-dues',
  'cat-hobbies',
  'cat-holiday-celebrations',
  'cat-home-decor',
  'cat-home-insurance',
  'cat-home-maintenance',
  'cat-home-supplies',
  'cat-hotels',
  'cat-housekeeping',
  'cat-income',
  'cat-insurance',
  'cat-interest-dividends',
  'cat-internet',
  'cat-investments',
  'cat-jewelry',
  'cat-lab-tests',
  'cat-laundry',
  'cat-lending',
  'cat-luggage',
  'cat-lunch',
  'cat-metro-subway',
  'cat-misc',
  'cat-mobile',
  'cat-mobile-recharge',
  'cat-movies',
  'cat-museums',
  'cat-nightlife',
  'cat-office-supplies',
  'cat-parking-tolls',
  'cat-pension',
  'cat-personal-care',
  'cat-pet-health',
  'cat-pets',
  'cat-pharmacy',
  'cat-professional-services',
  'cat-property-tax',
  'cat-public-transit',
  'cat-recreation',
  'cat-refunds',
  'cat-rental-income',
  'cat-rental-leasing',
  'cat-rent-mortgage',
  'cat-retirement-fund',
  'cat-salary',
  'cat-sales',
  'cat-scooter',
  'cat-security',
  'cat-shipping-post',
  'cat-shopping',
  'cat-sip-mutual-funds',
  'cat-snacks-beverages',
  'cat-souvenirs',
  'cat-spa',
  'cat-sports',
  'cat-stocks-equities',
  'cat-streaming',
  'cat-subscriptions',
  'cat-supplements',
  'cat-taxes',
  'cat-taxi-rides',
  'cat-tax-prep',
  'cat-tech',
  'cat-therapy',
  'cat-trains-rail',
  'cat-transit',
  'cat-travel-activities',
  'cat-travel-car-rental',
  'cat-travel-insurance',
  'cat-tutoring-courses',
  'cat-uncategorized',
  'cat-vacations',
  'cat-vehicle',
  'cat-vehicle-insurance',
  'cat-vehicle-registration',
  'cat-vehicle-service',
  'cat-visas',
  'cat-waste',
  'cat-water',
]);

/**
 * Mirrors Flutter `hasWalletUserData` across all user-data collections.
 */
export function hasWalletUserData(snapshot: LedgerSnapshot): boolean {
  if (
    snapshot.accounts.length > 0 ||
    snapshot.transactions.length > 0 ||
    snapshot.captureCandidates.length > 0 ||
    snapshot.importBatches.length > 0 ||
    snapshot.exchangeRates.length > 0
  ) {
    return true;
  }
  const prefs = snapshot.preferences as Record<string, unknown>;
  for (const key of [
    'savedTags',
    'automationRules',
    'loanPriorityIds',
    'merchantCategoryRules',
    'futureGenerationRules',
  ]) {
    const val = prefs[key];
    if (Array.isArray(val) && val.length > 0) return true;
  }
  return snapshot.categories.some((c) => !DEFAULT_CATEGORY_IDS.has(c.id));
}

/**
 * Mirrors `LedgerState.isIncomingLedgerSafer` in ledger_models.dart: guards
 * against an empty/outdated remote snapshot silently destroying data that is
 * newer or more complete locally.
 */
export function isIncomingSnapshotSafer(
  local: LedgerSnapshot,
  incoming: LedgerSnapshot,
): boolean {
  if (!hasWalletUserData(incoming) && hasWalletUserData(local)) return false;
  if (incoming.accounts.length === 0 && local.accounts.length > 0) return false;
  if (incoming.transactions.length === 0 && local.transactions.length > 0) return false;
  if (incoming.transactions.length < local.transactions.length) return false;

  const byRecency = (a: TransactionRecord, b: TransactionRecord) =>
    Date.parse(b.occurredAt) - Date.parse(a.occurredAt);
  const localTop = [...local.transactions].sort(byRecency).slice(0, 5);
  const incomingTop = [...incoming.transactions].sort(byRecency).slice(0, 5);

  for (let i = 0; i < localTop.length; i++) {
    if (i >= incomingTop.length) break;
    if (Date.parse(localTop[i].occurredAt) > Date.parse(incomingTop[i].occurredAt)) {
      return false;
    }
  }
  return true;
}
